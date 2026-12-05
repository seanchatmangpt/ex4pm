defmodule Mix.Tasks.Ex4pm.OcelToLatexTest do
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ex4pm.OcelToLatex

  @minimal_ndjson """
  {"ocel:id":"c1","ocel:activity":"widget.make","ocel:omap":["o1"],"ocel:vmap":{"duration_ms":3}}
  {"ocel:id":"c1","ocel:activity":"widget.ship","ocel:omap":["o1"],"ocel:vmap":{"duration_ms":5}}
  """

  setup do
    root = Path.join(System.tmp_dir!(), "ocel_latex_#{System.unique_integer([:positive])}")
    project = Path.join(root, "project")
    File.mkdir_p!(project)
    on_exit(fn -> File.rm_rf!(root) end)
    {:ok, root: root, project: project}
  end

  test "output escaping cwd raises Mix.Error and writes nothing", %{root: root, project: project} do
    File.write!(Path.join(project, "log.ndjson"), @minimal_ndjson)

    error =
      File.cd!(project, fn ->
        assert_raise Mix.Error, fn ->
          OcelToLatex.run(["log.ndjson", "--output", "../x.tex"])
        end
      end)

    assert error.message =~ "outside project root"
    refute File.exists?(Path.join(root, "x.tex"))
  end

  test "input with .. escaping root is refused and nothing is written",
       %{root: root, project: project} do
    File.write!(Path.join(root, "secret.ndjson"), "{}\n")

    assert {:error, {:path_outside_roots, _}} =
             Ex4pmEngine.OcelToLatex.export_latex(
               Path.join(project, "../secret.ndjson"),
               root: project,
               output: Path.join(project, "o.tex")
             )

    refute File.exists?(Path.join(project, "o.tex"))
  end

  test "input via symlink escaping root is refused and nothing is written",
       %{root: root, project: project} do
    outside = Path.join(root, "outside.ndjson")
    File.write!(outside, "{}\n")
    link = Path.join(project, "link.ndjson")
    :ok = File.ln_s(outside, link)

    assert {:error, {:path_outside_roots, _}} =
             Ex4pmEngine.OcelToLatex.export_latex(link,
               root: project,
               output: Path.join(project, "o.tex")
             )

    refute File.exists?(Path.join(project, "o.tex"))
  end

  test "mix task raises on escaping input", %{root: root, project: project} do
    File.write!(Path.join(root, "secret.ndjson"), "{}\n")

    error =
      File.cd!(project, fn ->
        assert_raise Mix.Error, fn ->
          OcelToLatex.run(["../secret.ndjson", "--output", "out/t.tex"])
        end
      end)

    assert error.message =~ "outside project root"
    refute File.exists?(Path.join(project, "out/t.tex"))
  end

  test "unwritable output returns error tuple instead of raising", %{project: project} do
    blocker = Path.join(project, "blocker")
    File.write!(blocker, "file")
    input = Path.join(project, "log.ndjson")
    File.write!(input, "{}\n")

    assert {:error, {:write_failed, _}} =
             Ex4pmEngine.OcelToLatex.export_latex(input,
               root: project,
               output: Path.join(blocker, "sub/t.tex")
             )
  end

  test "output inside cwd writes the file", %{project: project} do
    File.write!(Path.join(project, "log.ndjson"), @minimal_ndjson)

    File.cd!(project, fn ->
      OcelToLatex.run(["log.ndjson", "--output", "out/t.tex"])
    end)

    assert File.exists?(Path.join(project, "out/t.tex"))
  end

  test "missing input returns typed error and writes nothing", %{project: project} do
    missing = Path.join(project, "missing.ndjson")
    output = Path.join(project, "out/t.tex")

    assert {:error, {:input_missing, ^missing}} =
             Ex4pmEngine.OcelToLatex.export_latex(missing, root: project, output: output)

    refute File.exists?(output)
  end

  test "mix task raises on missing input and writes nothing", %{project: project} do
    error =
      File.cd!(project, fn ->
        assert_raise Mix.Error, fn ->
          OcelToLatex.run(["missing.ndjson", "--output", "out/t.tex"])
        end
      end)

    assert error.message =~ "input_missing"
    refute File.exists?(Path.join(project, "out/t.tex"))
  end

  test "real minimal ndjson yields tables from its own data", %{project: project} do
    input = Path.join(project, "log.ndjson")
    output = Path.join(project, "out/t.tex")
    File.write!(input, @minimal_ndjson)

    assert {:ok, content} =
             Ex4pmEngine.OcelToLatex.export_latex(input, root: project, output: output)

    assert File.read!(output) == content
    assert content =~ "widget.make"
    assert content =~ "widget.ship"
    refute content =~ "647238"
    refute content =~ "capability_liveness"
  end
end
