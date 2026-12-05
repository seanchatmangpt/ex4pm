defmodule Ex4pm.Engine.FerroplanAtomsTest do
  use ExUnit.Case, async: false

  alias Ex4pm.Engine.Ferroplan
  alias Ex4pm.Engine.Ferroplan.Session

  @slack 50

  setup do
    # Wait for supervised async :boot (handle_continue) so background module
    # loading does not pollute :erlang.system_info(:atom_count) deltas.
    if pid = Process.whereis(Ex4pmEngine.Wasm.Host), do: :sys.get_state(pid)
    :ok
  end

  test "op_atom maps allowlisted ops and folds unknown ones without minting" do
    assert Ferroplan.op_atom("plan") == :plan
    assert Ferroplan.op_atom("htn_plan") == :htn_plan
    assert Session.op_atom("think") == :think

    tag = Integer.to_string(System.unique_integer([:positive]))
    before = :erlang.system_info(:atom_count)

    for i <- 1..1_000 do
      assert Ferroplan.op_atom("evil_#{tag}_#{i}") == :unknown_op
      assert Session.op_atom("evil_#{tag}_#{i}") == :unknown_op
    end

    assert :erlang.system_info(:atom_count) - before <= @slack
  end

  test "unknown operation yields a typed refusal and does not grow the atom table" do
    # Warm up refusal + Inspect protocol paths before snapshotting atom_count.
    {:error, warmup} = Ferroplan.execute(:ferroplan_warmup_unknown, %{}, [])
    _ = inspect(warmup)

    before = :erlang.system_info(:atom_count)

    for i <- 1..1_000 do
      assert {:error, %{} = refusal} = Ferroplan.execute(:"never_#{i}_unknown", %{}, [])
      assert inspect(refusal) =~ "ferroplan_unsupported_operation"
    end

    # the 1_000 atoms above are minted by the test itself; the engine adds none
    assert :erlang.system_info(:atom_count) - before <= 1_000 + @slack
  end
end
