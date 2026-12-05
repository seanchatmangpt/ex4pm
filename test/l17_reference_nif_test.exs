defmodule L17ReferenceNifTest do
  use ExUnit.Case, async: false

  alias Ex4pm.Qualification.ReferenceNif

  setup do
    old = System.get_env("EX4PM_REFERENCE_NIF")
    old_opt = System.get_env("EX4PM_ALLOW_REFERENCE_NIF")

    on_exit(fn ->
      restore("EX4PM_REFERENCE_NIF", old)
      restore("EX4PM_ALLOW_REFERENCE_NIF", old_opt)
    end)
  end

  defp restore(k, nil), do: System.delete_env(k)
  defp restore(k, v), do: System.put_env(k, v)

  test "refuses without explicit opt-in even when path env is set" do
    System.delete_env("EX4PM_ALLOW_REFERENCE_NIF")
    System.put_env("EX4PM_REFERENCE_NIF", "/tmp/evil.dylib")
    assert {:error, :reference_nif_not_opted_in} = ReferenceNif.load_nif()
  end

  test "opted in: relative path refused" do
    System.put_env("EX4PM_ALLOW_REFERENCE_NIF", "1")
    System.put_env("EX4PM_REFERENCE_NIF", "evil.dylib")
    assert {:error, :reference_nif_path_not_absolute} = ReferenceNif.load_nif()
  end

  test "opted in: existing file outside allowlist refused" do
    dir = Path.join(System.tmp_dir!(), "l17_nif_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    file = Path.join(dir, "x.so")
    File.write!(file, "not a nif")

    System.put_env("EX4PM_ALLOW_REFERENCE_NIF", "1")
    System.put_env("EX4PM_REFERENCE_NIF", file)
    assert {:error, :reference_nif_path_outside_allowlist} = ReferenceNif.load_nif()
  end

  test "allowlisted garbage file yields typed load error, VM survives" do
    dir = Path.join(System.tmp_dir!(), "l17_nif_ok_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    file = Path.join(dir, "garbage.so")
    File.write!(file, "not a nif")

    assert {:ok, _} = ReferenceNif.admit_path(file, [dir])
    System.put_env("EX4PM_ALLOW_REFERENCE_NIF", "1")
    System.put_env("EX4PM_REFERENCE_NIF", file)

    Application.put_env(:ex4pm, :reference_nif_dirs, [dir])
    on_exit(fn -> Application.delete_env(:ex4pm, :reference_nif_dirs) end)

    assert {:error, {:reference_nif_load_failed, _}} = ReferenceNif.load_nif()
    assert Process.alive?(self())
  end

  test "symlink escaping the allowlist is refused" do
    base = Path.join(System.tmp_dir!(), "l17_nif_ln_#{System.unique_integer([:positive])}")
    allowed = Path.join(base, "allowed")
    outside = Path.join(base, "outside")
    File.mkdir_p!(allowed)
    File.mkdir_p!(outside)
    on_exit(fn -> File.rm_rf!(base) end)
    File.write!(Path.join(outside, "x.so"), "x")
    File.ln_s!(Path.join(outside, "x.so"), Path.join(allowed, "link.so"))

    assert {:error, :reference_nif_path_outside_allowlist} =
             ReferenceNif.admit_path(Path.join(allowed, "link.so"), [allowed])
  end
end
