# Typed prerequisite exclusion (V2611-4013/4014): tests tagged
# :requires_rdflib_venv / :requires_live_ocel FAIL loudly when their prerequisite is
# missing. Only with EX4PM_ALLOW_SKIP_PREREQ=1 are they excluded (ExUnit shows them as
# excluded, never as a green pass).
prereq_excludes =
  if System.get_env("EX4PM_ALLOW_SKIP_PREREQ") == "1" do
    [
      if(not File.regular?("/tmp/airo-venv/bin/python"), do: :requires_rdflib_venv),
      if(not File.exists?("/Users/sac/xaas/priv/ocel/ash-actions.ndjson"),
        do: :requires_live_ocel
      )
    ]
    |> Enum.reject(&is_nil/1)
  else
    []
  end

ExUnit.start(exclude: [:chicago, :integration, :stress, :live_external] ++ prereq_excludes)

# test/demo_web (Phoenix/LiveView demo harness) isn't part of the shipped
# :ex4pm application (it moved out of lib/ on purpose — see docs/ARCHITECTURE.md)
# so its supervision tree (formerly the standalone Ex4pmWeb.Application) has
# to be started here, test-only, for the demo controller/LiveView tests.
if Code.ensure_loaded?(Ex4pmWeb.Endpoint) do
  broadcast_fn = fn event_type, data ->
    Phoenix.PubSub.broadcast(
      Ex4pmWeb.PubSub,
      "process_intelligence:live",
      {:miner_update, event_type, data}
    )
  end

  children = [
    Ex4pmWeb.Telemetry,
    {Phoenix.PubSub, name: Ex4pmWeb.PubSub},
    {Ex4pm.Engine.OnlineMiner, [name: Ex4pm.Engine.OnlineMiner, subscriber: broadcast_fn]},
    {Ex4pmEngine.Autonomic.ClosedLoop, [interval_ms: 3000]},
    Ex4pmWeb.Endpoint
  ]

  {:ok, _pid} = Supervisor.start_link(children, strategy: :one_for_one, name: Ex4pmWeb.Supervisor)
end
