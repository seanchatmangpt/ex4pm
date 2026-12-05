defmodule Ex4pm.Standing.CodedAtomsTest do
  use ExUnit.Case, async: false

  alias Ex4pm.Standing.Coded

  @slack 50

  setup do
    if pid = Process.whereis(Ex4pmEngine.Wasm.Host), do: :sys.get_state(pid)
    :ok
  end

  test "closed vocabulary parses; unknown standings map to :unverified without minting atoms" do
    assert {:ok, %Coded{standing: :partial_alive, code: "X"}} = Coded.parse("PARTIAL_ALIVE[X]")
    assert {:ok, %Coded{standing: :pass}} = Coded.parse("PASS")
    assert {:ok, %Coded{standing: :partial}} = Coded.parse("PARTIAL")
    assert {:ok, %Coded{standing: :unverified, code: "c"}} = Coded.parse("WARMUP_UNKNOWN[c]")

    tag = Integer.to_string(System.unique_integer([:positive]))
    before = :erlang.system_info(:atom_count)

    for i <- 1..1_000 do
      assert {:ok, %Coded{standing: :unverified, code: "c"}} =
               Coded.parse("HOSTILE_#{tag}_#{i}[c]")
    end

    assert :erlang.system_info(:atom_count) - before <= @slack
  end
end
