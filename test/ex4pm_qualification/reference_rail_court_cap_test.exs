defmodule Ex4pm.Qualification.ReferenceRailCourtCapTest do
  use ExUnit.Case, async: true

  alias Ex4pm.Qualification.ReferenceRailCourt

  test "cap_body admits at the limit and refuses past it with a typed error" do
    assert {:ok, "abcd"} = ReferenceRailCourt.cap_body("abcd", 4)
    assert {:error, {:response_too_large, 5, 4}} = ReferenceRailCourt.cap_body("abcde", 4)
  end
end
