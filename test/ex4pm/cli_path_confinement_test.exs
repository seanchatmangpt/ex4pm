defmodule Ex4pm.CliPathConfinementTest do
  use ExUnit.Case, async: true

  setup do
    base = Path.join(System.tmp_dir!(), "ex4pm_cli_confine_#{System.unique_integer([:positive])}")
    root = Path.join(base, "root")
    File.mkdir_p!(root)
    File.write!(Path.join(base, "secret.txt"), "secret")
    File.write!(Path.join(root, "ok.txt"), "inside")
    on_exit(fn -> File.rm_rf!(base) end)
    {:ok, base: base, root: root}
  end

  test "in-root read succeeds", %{root: root} do
    assert {:ok, "inside"} = Ex4pm.CLI.read_confined(Path.join(root, "ok.txt"), root)
  end

  test "../ escape is refused and bytes are not read", %{root: root} do
    assert {:error, {:path_outside_roots, _}} =
             Ex4pm.CLI.read_confined(Path.join(root, "../secret.txt"), root)
  end

  test "symlink escaping the root is refused", %{base: base, root: root} do
    link = Path.join(root, "link.txt")
    :ok = File.ln_s(Path.join(base, "secret.txt"), link)
    assert {:error, {:path_outside_roots, _}} = Ex4pm.CLI.read_confined(link, root)
  end

  test "latex export writes in-root and refuses ../ output", %{base: base, root: root} do
    input = Path.join(root, "log.ndjson")

    File.write!(input, """
    {"ocel:id":"c1","ocel:activity":"widget.make","ocel:omap":["o1"],"ocel:vmap":{"duration_ms":3}}
    {"ocel:id":"c1","ocel:activity":"widget.ship","ocel:omap":["o1"],"ocel:vmap":{"duration_ms":5}}
    """)

    inside = Path.join(root, "out/t.tex")
    assert {:ok, _} = Ex4pmEngine.OcelToLatex.export_latex(input, output: inside, root: root)
    assert File.exists?(inside)

    escaped = Path.join(root, "../escaped.tex")

    assert {:error, {:path_outside_roots, _}} =
             Ex4pmEngine.OcelToLatex.export_latex(input, output: escaped, root: root)

    refute File.exists?(Path.join(base, "escaped.tex"))
  end

  test "latex export of a nonexistent in-root input returns typed error and writes nothing",
       %{root: root} do
    missing = Path.join(root, "absent.ndjson")
    output = Path.join(root, "out/absent.tex")

    assert {:error, {:input_missing, ^missing}} =
             Ex4pmEngine.OcelToLatex.export_latex(missing, output: output, root: root)

    refute File.exists?(output)
  end
end
