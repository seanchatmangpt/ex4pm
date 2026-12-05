defmodule Ex4pm.Core.BoundedFileTest do
  use ExUnit.Case, async: true

  alias Ex4pm.Core.BoundedFile
  alias Ex4pm.Refusal

  doctest Ex4pm.Core.BoundedFile

  @moduletag :tmp_dir

  test "valid small file is read", %{tmp_dir: dir} do
    path = Path.join(dir, "ok.bin")
    File.write!(path, "abc")
    assert {:ok, "abc"} = BoundedFile.read(path)
  end

  test "file over the bound is refused before reading", %{tmp_dir: dir} do
    path = Path.join(dir, "big.bin")
    File.write!(path, String.duplicate("x", 11))

    assert {:error, %Refusal{code: :file_too_large, details: %{bytes: 11, maximum: 10}}} =
             BoundedFile.read(path, 10)
  end

  test "sparse file just past the default 64 MiB bound is refused", %{tmp_dir: dir} do
    path = Path.join(dir, "sparse.bin")
    {:ok, io} = File.open(path, [:write, :binary])
    {:ok, _} = :file.position(io, BoundedFile.default_max_bytes())
    :ok = IO.binwrite(io, "x")
    File.close(io)

    assert {:error, %Refusal{code: :file_too_large}} = BoundedFile.read(path)
  end

  test "directory and symlink are refused as non-regular", %{tmp_dir: dir} do
    assert {:error, %Refusal{code: :non_regular_file_refused}} = BoundedFile.read(dir)

    target = Path.join(dir, "t.bin")
    link = Path.join(dir, "l.bin")
    File.write!(target, "abc")
    :ok = File.ln_s(target, link)
    assert {:error, %Refusal{code: :non_regular_file_refused}} = BoundedFile.read(link)
  end
end
