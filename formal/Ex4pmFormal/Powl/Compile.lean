import Ex4pmFormal.Powl.Semantics

namespace Ex4pmFormal.Powl

/-- POWL 1.0 formal executable projection: finite bounded trace fragment set.
Non-block POWL 2.0 nets (N-posets and cyclic choice graphs) are lifted by the
Kourani POWL 2.0 engine (`planlaw_wasm.wasm` / `Ex4pm.Engine.Planlaw`).
The independent Elixir court separately checks each fragment against the actual
Reactor compiler, so this theorem cannot self-certify production lowering. -/
def compile (p : Syntax) : Exec := .finiteFragments (language p)

end Ex4pmFormal.Powl
