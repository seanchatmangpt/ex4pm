defmodule Ex4pmEngine.Wasm.DiscoverTest do
  use ExUnit.Case, async: true

  alias Ex4pmEngine.Wasm.Discover
  alias Ex4pm.Refusal

  @subject %{traces: [["a", "b", "c"], ["a", "b"]]}

  test "id/supports?/available? reflect the discover engine contract" do
    assert Discover.id() == :wasm_discover
    assert Discover.supports?(:discover, [])
    refute Discover.supports?(:conform, [])
    refute Discover.available?(wasm_default: false)
  end

  test "no transport callback is a typed unavailable refusal" do
    assert {:error, %Refusal{code: :discover_wasm_unavailable}} =
             Discover.execute(:discover, @subject, wasm_default: false)
  end
end
