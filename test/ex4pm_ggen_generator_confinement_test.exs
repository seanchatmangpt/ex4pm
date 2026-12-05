defmodule Ex4pm.Ggen.GeneratorConfinementTest do
  use ExUnit.Case, async: true

  alias Ex4pm.Ggen.Generator
  alias Ex4pm.PathConfinement

  doctest Ex4pm.PathConfinement

  setup do
    root = Path.join(System.tmp_dir!(), "gen_confine_#{System.unique_integer([:positive])}")
    outside = Path.join(System.tmp_dir!(), "gen_outside_#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    File.mkdir_p!(outside)
    on_exit(fn -> File.rm_rf!(root) && File.rm_rf!(outside) end)

    File.write!(Path.join(root, "o.ttl"), "ex4pm:x ex4pm:hasStanding ex4pm:ALIVE .\n")
    File.write!(Path.join(root, "t.eex"), "<%= length(@standings) %>")

    unit = %{
      ontology: Path.join(root, "o.ttl"),
      queries: %{},
      template: Path.join(root, "t.eex"),
      out: Path.join(root, "out/result.txt")
    }

    %{root: root, outside: outside, unit: unit}
  end

  test "renders and writes inside the root", %{root: root, unit: unit} do
    assert {:ok, "1"} = Generator.render(unit, nil, root: root)
    assert File.read!(unit.out) == "1"
  end

  test "refuses a destination outside the root and writes nothing", %{
    root: root,
    outside: outside,
    unit: unit
  } do
    dest = Path.join(outside, "pwn.txt")
    assert {:error, {:path_outside_roots, _}} = Generator.render(unit, dest, root: root)
    refute File.exists?(dest)
  end

  test "refuses a template outside the root and does not evaluate it", %{
    root: root,
    outside: outside,
    unit: unit
  } do
    marker = Path.join(outside, "eval_marker")
    tpl = Path.join(outside, "evil.eex")
    File.write!(tpl, "<%= File.write!(#{inspect(marker)}, \"x\") %>")

    assert {:error, {:path_outside_roots, _}} =
             Generator.render(%{unit | template: tpl}, nil, root: root)

    refute File.exists?(marker)
  end

  test "refuses a symlink inside the root that points outside", %{
    root: root,
    outside: outside,
    unit: unit
  } do
    link = Path.join(root, "link")
    :ok = File.ln_s(outside, link)

    assert {:error, {:path_outside_roots, _}} =
             Generator.render(unit, Path.join(link, "x.txt"), root: root)

    refute File.exists?(Path.join(outside, "x.txt"))
    refute PathConfinement.within?(Path.join(link, "x.txt"), root)
  end

  test "link/../x resolves like the OS when link is a symlink to another dir", %{
    root: root,
    outside: outside
  } do
    target_dir = Path.join(outside, "target_dir")
    File.mkdir_p!(target_dir)
    File.write!(Path.join(outside, "x"), "outside-x")
    File.write!(Path.join(root, "x"), "root-x")

    :ok = File.ln_s(target_dir, Path.join(root, "link"))

    expected = Path.join(PathConfinement.resolve(outside), "x")
    assert PathConfinement.resolve(Path.join([root, "link", "..", "x"])) == expected
    # the OS agrees: reading through the path yields the outside file
    assert File.read!(Path.join([root, "link", "..", "x"])) == "outside-x"
    refute PathConfinement.within?(Path.join([root, "link", "..", "x"]), root)

    # `..` inside a symlink target pops the already-resolved accumulator too
    :ok = File.ln_s("link/../x", Path.join(root, "link2"))
    assert PathConfinement.resolve(Path.join(root, "link2")) == expected
    refute PathConfinement.within?(Path.join(root, "link2"), root)
  end

  # The tmp dir prefix may itself contain symlinks (macOS /var -> /private/var),
  # which would cost hops. Resolve the root first so only the chain's links count.
  defp build_chain(root, hops, prefix) do
    real = Path.join(root, "real")
    File.mkdir_p!(real)

    Enum.reduce(1..hops, real, fn i, prev ->
      link = Path.join(root, "#{prefix}#{i}")
      :ok = File.ln_s(prev, link)
      link
    end)
  end

  test "a 32-hop symlink chain inside the root is accepted", %{root: root} do
    root = PathConfinement.resolve(root)
    tip = build_chain(root, 32, "a")
    assert {:ok, resolved} = PathConfinement.confine(tip, root)
    assert resolved == PathConfinement.resolve(Path.join(root, "real"))
    assert PathConfinement.within?(tip, root)
  end

  test "a 33-hop symlink chain is refused with :eloop, not followed open", %{root: root} do
    root = PathConfinement.resolve(root)
    tip = build_chain(root, 33, "b")
    assert {:error, :eloop} = PathConfinement.confine(tip, root)
    assert {:error, :eloop} = PathConfinement.resolve_checked(tip)
    refute PathConfinement.within?(tip, root)
    assert {:error, :eloop} = PathConfinement.confine(Path.join(tip, "x.txt"), root)
  end

  test "the link budget boundary is exactly 32 under one root", %{root: root} do
    root = PathConfinement.resolve(root)
    ok_tip = build_chain(root, 32, "ok")
    over_tip = build_chain(root, 33, "over")

    assert {:ok, _} = PathConfinement.confine(ok_tip, root)
    assert {:error, :eloop} = PathConfinement.confine(over_tip, root)
  end

  test "refuses an ontology outside the root", %{root: root, outside: outside, unit: unit} do
    onto = Path.join(outside, "o.ttl")
    File.write!(onto, "ex4pm:x ex4pm:hasStanding ex4pm:ALIVE .\n")

    assert {:error, {:path_outside_roots, _}} =
             Generator.render(%{unit | ontology: onto}, nil, root: root)

    refute File.exists?(unit.out)
  end

  test "refuses a query outside the root", %{root: root, outside: outside, unit: unit} do
    q = Path.join(outside, "q.rq")
    File.write!(q, "SELECT * WHERE {}")

    assert {:error, {:path_outside_roots, _}} =
             Generator.render(%{unit | queries: %{"q" => q}}, nil, root: root)

    refute File.exists?(unit.out)
  end

  test "accepts a query inside the root", %{root: root, unit: unit} do
    q = Path.join(root, "q.rq")
    File.write!(q, "SELECT * WHERE {}")
    assert {:ok, "1"} = Generator.render(%{unit | queries: %{"q" => q}}, nil, root: root)
  end
end
