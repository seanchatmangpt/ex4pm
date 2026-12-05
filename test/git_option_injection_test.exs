defmodule Ex4pm.GitOptionInjectionTest do
  use ExUnit.Case, async: true

  alias Ex4pm.Evidence.GitContainment
  alias Ex4pmEvidence.Engine

  setup do
    dir = Path.join(System.tmp_dir!(), "ex4pm_inject_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    git!(dir, ["init", "-q", "-b", "main"])
    git!(dir, ["config", "user.email", "t@ex4pm.local"])
    git!(dir, ["config", "user.name", "T"])
    File.write!(Path.join(dir, "a.txt"), "a")
    git!(dir, ["add", "a.txt"])
    git!(dir, ["commit", "-q", "-m", "c1"])
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  defp git!(cwd, args) do
    {out, 0} = System.cmd("git", args, cd: cwd, stderr_to_stdout: true)
    out
  end

  test "option-shaped refs are refused and create no file", %{dir: dir} do
    target =
      Path.join(System.tmp_dir!(), "ex4pm_inject_out_#{System.unique_integer([:positive])}")

    on_exit(fn -> File.rm_rf(target) end)
    bad = "--output=#{target}"

    assert {:error, {:invalid_git_ref, ^bad}} = GitContainment.ancestor?(bad, "main", cwd: dir)
    assert {:error, {:invalid_git_ref, ^bad}} = GitContainment.ancestor?("main", bad, cwd: dir)
    assert {:error, {:invalid_git_ref, ^bad}} = GitContainment.ahead_behind(bad, "main", cwd: dir)
    assert {:error, {:invalid_git_ref, ^bad}} = GitContainment.ahead_behind("main", bad, cwd: dir)

    assert {:error, {:invalid_git_ref, ^bad}} =
             GitContainment.containment_receipt("main", bad, "main", cwd: dir)

    refute File.exists?(target)
  end

  test "whitespace, control chars and range syntax are refused" do
    for v <- ["a b", "a\nb", "a\0b", "a..b", ""] do
      assert {:error, {:invalid_git_ref, ^v}} = GitContainment.validate_ref(v)
    end

    assert GitContainment.validate_ref("origin/main") == :ok
    assert GitContainment.validate_ref(String.duplicate("a", 40)) == :ok
  end

  test "valid refs still work", %{dir: dir} do
    assert GitContainment.ancestor?("main", "main", cwd: dir) == true
    assert GitContainment.ahead_behind("main", "main", cwd: dir) == %{ahead: 0, behind: 0}
  end

  test "spdx manifest refuses paths escaping the evidence root", %{dir: dir} do
    outside = Path.join(System.tmp_dir!(), "ex4pm_outside_#{System.unique_integer([:positive])}")
    File.write!(outside, "secret")
    on_exit(fn -> File.rm(outside) end)

    assert {:error, {:path_escapes_evidence_root, ^outside}} =
             Engine.build_spdx_manifest(root: dir, files: [outside])

    assert {:error, {:path_escapes_evidence_root, _}} =
             Engine.build_spdx_manifest(root: dir, files: ["../#{Path.basename(outside)}"])

    assert {:ok, %{files: [%{file: "a.txt"}]}} =
             Engine.build_spdx_manifest(root: dir, files: ["a.txt"])
  end

  test "spdx manifest refuses a symlink inside root pointing outside", %{dir: dir} do
    outside = Path.join(System.tmp_dir!(), "ex4pm_symout_#{System.unique_integer([:positive])}")
    File.write!(outside, "secret")
    on_exit(fn -> File.rm(outside) end)
    :ok = File.ln_s(outside, Path.join(dir, "link_out.txt"))

    assert {:error, {:path_escapes_evidence_root, "link_out.txt"}} =
             Engine.build_spdx_manifest(root: dir, files: ["link_out.txt"])
  end

  test "spdx manifest accepts a symlink inside root pointing inside root", %{dir: dir} do
    :ok = File.ln_s("a.txt", Path.join(dir, "link_in.txt"))

    assert {:ok, %{files: [%{file: "link_in.txt", hash: via_link}]}} =
             Engine.build_spdx_manifest(root: dir, files: ["link_in.txt"])

    assert {:ok, %{files: [%{hash: direct}]}} =
             Engine.build_spdx_manifest(root: dir, files: ["a.txt"])

    assert via_link == direct
  end

  test "spdx manifest refuses a symlink loop", %{dir: dir} do
    :ok = File.ln_s("loop_b", Path.join(dir, "loop_a"))
    :ok = File.ln_s("loop_a", Path.join(dir, "loop_b"))

    assert {:error, {:path_escapes_evidence_root, "loop_a"}} =
             Engine.build_spdx_manifest(root: dir, files: ["loop_a"])
  end

  test "spdx manifest refuses a relative .. link target escaping root", %{dir: dir} do
    outside = Path.join(System.tmp_dir!(), "ex4pm_dotdot_#{System.unique_integer([:positive])}")
    File.write!(outside, "secret")
    on_exit(fn -> File.rm(outside) end)
    :ok = File.ln_s("../#{Path.basename(outside)}", Path.join(dir, "rel_out.txt"))

    assert {:error, {:path_escapes_evidence_root, "rel_out.txt"}} =
             Engine.build_spdx_manifest(root: dir, files: ["rel_out.txt"])
  end

  test "spdx manifest refuses a dangling symlink", %{dir: dir} do
    :ok = File.ln_s("missing_target.txt", Path.join(dir, "dangling.txt"))

    assert {:error, {:file_read_failed, "dangling.txt", :dangling_symlink}} =
             Engine.build_spdx_manifest(root: dir, files: ["dangling.txt"])
  end

  test "spdx manifest admits an in-root regular file with its content hash", %{dir: dir} do
    expected = :crypto.hash(:sha256, "a") |> Base.encode16(case: :lower)

    assert {:ok, %{files: [%{file: "a.txt", hash: ^expected}]}} =
             Engine.build_spdx_manifest(root: dir, files: ["a.txt"])
  end

  test "spdx manifest refuses non-regular files inside root", %{dir: dir} do
    File.mkdir_p!(Path.join(dir, "sub"))

    assert {:error, {:not_regular_file, "sub"}} =
             Engine.build_spdx_manifest(root: dir, files: ["sub"])
  end
end
