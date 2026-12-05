defmodule Ex4pmEngine.Cognition.PrologAtomsTest do
  use ExUnit.Case, async: false

  alias Ex4pmEngine.Cognition.Prolog

  @slack 50

  setup do
    if pid = Process.whereis(Ex4pmEngine.Wasm.Host), do: :sys.get_state(pid)
    :ok
  end

  test "resolution still answers queries" do
    kb =
      Prolog.new()
      |> Prolog.assert_fact({:parent, :tom, :bob})
      |> Prolog.assert_fact({:parent, :bob, :ann})
      |> Prolog.assert_rule({:grand, :X, :Z}, [{:parent, :X, :Y}, {:parent, :Y, :Z}])

    assert [_ | _] = Prolog.query(kb, {:grand, :tom, :W})
  end

  test "rename_vars does not mint atoms per depth/query" do
    kb =
      Prolog.new()
      |> Prolog.assert_rule({:loop, :X}, [{:loop, :X}])
      |> Prolog.assert_fact({:edge, :a, :b})

    Prolog.query(kb, {:loop, :Start})
    before = :erlang.system_info(:atom_count)

    # Each iteration uses a DISTINCT variable name prefix; the recursive rule
    # runs to the depth cap, renaming variables at every level. Name-derived
    # atom minting would grow atom_count by roughly iterations * depth.
    # Query vars are built once per iteration (iterations * 2 atoms, bounded
    # below by the slack accounted for in the assertion).
    iterations = 100

    for i <- 1..iterations do
      v = String.to_atom("Qv#{i}_#{System.unique_integer([:positive])}")
      Prolog.query(kb, {:loop, v})
    end

    delta_after_loop = :erlang.system_info(:atom_count) - before
    # test-side atoms for the variable names themselves
    assert delta_after_loop - iterations < @slack

    mid = :erlang.system_info(:atom_count)

    vars =
      for i <- 1..iterations, do: String.to_atom("Qe#{i}_#{System.unique_integer([:positive])}")

    created = :erlang.system_info(:atom_count) - mid
    after_vars = :erlang.system_info(:atom_count)

    for v <- vars, do: Prolog.query(kb, {:edge, v, :R})
    for v <- vars, do: Prolog.query(kb, {:loop, v})

    # atoms created by the test itself (var names) are excluded; engine delta must be small
    assert :erlang.system_info(:atom_count) - after_vars < @slack
    assert created >= 0
  end
end
