defmodule Ex4pmCore.WS5.AshDependencyBandTest do
  use ExUnit.Case, async: true

  test "canonical core remains on Ash 3.38 floor (post-breach)" do
    source = File.read!("mix.exs")
    assert source =~ ~s({:ash, "~> 3.38"})
  end
end
