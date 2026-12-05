defmodule Ex4pm.BoundedStateTest do
  @moduledoc """
  Real processes, real ETS, real wasm: state keyed by external data stays within its cap
  after cap+N inserts, and recent entries survive.
  """
  use ExUnit.Case, async: false

  alias Ex4pm.Engine.{CallLog, OnlineMiner}
  alias Ex4pm.Engine.Discovery.Incremental
  alias Ex4pm.Event
  alias Ex4pmEngine.Wasm.Admission

  defp ev(i, case_id, activity \\ "a") do
    %Event{
      id: "e#{i}",
      activity: activity,
      timestamp: "2026-01-01T00:00:00Z",
      object_ids: [case_id],
      relationships: [],
      attributes: %{}
    }
  end

  describe "OnlineMiner" do
    test "tracked runs and activities are capped; recent runs survive; evicted counted" do
      {:ok, pid} =
        OnlineMiner.start_link(
          name: :"miner_#{System.unique_integer([:positive])}",
          max_tracked_runs: 5,
          max_activities: 4
        )

      for i <- 1..12 do
        :ok =
          OnlineMiner.ingest(
            %{id: "e#{i}", activity: "act#{i}", attributes: %{"run_id" => "r#{i}"}},
            pid
          )
      end

      dfg = OnlineMiner.get_dfg(pid)
      summary = OnlineMiner.get_summary(pid)

      assert dfg.trace_count <= 5
      assert summary.evicted == 7
      assert summary.total_agents <= 5
      assert map_size(dfg.activities) <= 4

      runs = OnlineMiner.get_fleet_status(pid) |> Enum.map(& &1.run_id) |> Enum.sort()
      assert runs == ["r10", "r11", "r12", "r8", "r9"]
    end

    test "updating an old run protects it from eviction (least-recently-updated)" do
      {:ok, pid} =
        OnlineMiner.start_link(
          name: :"miner_#{System.unique_integer([:positive])}",
          max_tracked_runs: 3
        )

      ingest = fn r ->
        OnlineMiner.ingest(
          %{
            id: "e#{System.unique_integer([:positive])}",
            activity: "a",
            attributes: %{"run_id" => r}
          },
          pid
        )
      end

      Enum.each(["r1", "r2", "r3", "r1", "r4"], ingest)

      runs = OnlineMiner.get_fleet_status(pid) |> Enum.map(& &1.run_id) |> Enum.sort()
      assert runs == ["r1", "r3", "r4"]
    end

    test "evicting a run drops ALL its agents, including events without agent_id" do
      {:ok, pid} =
        OnlineMiner.start_link(
          name: :"miner_#{System.unique_integer([:positive])}",
          max_tracked_runs: 2
        )

      ing = fn run, attrs ->
        OnlineMiner.ingest(
          %{
            id: "e#{System.unique_integer([:positive])}",
            activity: "a",
            attributes: Map.put(attrs, "run_id", run)
          },
          pid
        )
      end

      ing.("r1", %{"agent_id" => "a1"})
      ing.("r1", %{"agent_id" => "a2"})
      ing.("r1", %{})
      ing.("r1", %{})
      ing.("r2", %{"agent_id" => "b1"})
      assert OnlineMiner.get_summary(pid).total_agents == 4

      ing.("r3", %{"agent_id" => "c1"})

      fleet = OnlineMiner.get_fleet_status(pid)
      assert fleet |> Enum.map(& &1.run_id) |> Enum.sort() == ["r2", "r3"]
      assert OnlineMiner.get_summary(pid).total_agents == 2
    end

    test "eviction withdraws the run's variant; a late return does not double-count" do
      {:ok, pid} =
        OnlineMiner.start_link(
          name: :"miner_#{System.unique_integer([:positive])}",
          max_tracked_runs: 1
        )

      ing = fn run ->
        OnlineMiner.ingest(
          %{
            id: "e#{System.unique_integer([:positive])}",
            activity: "a",
            attributes: %{"run_id" => run}
          },
          pid
        )
      end

      Enum.each(["r1", "r2", "r1"], ing)

      total = OnlineMiner.get_variants(pid) |> Enum.map(& &1.count) |> Enum.sum()
      assert total == 1
    end

    test "refusals are capped, newest kept; control under cap keeps all" do
      {:ok, pid} =
        OnlineMiner.start_link(
          name: :"miner_#{System.unique_integer([:positive])}",
          max_refusals: 5
        )

      for i <- 1..3 do
        :ok =
          OnlineMiner.ingest(
            %{id: "e#{i}", activity: "refusal.#{i}", attributes: %{"run_id" => "r"}},
            pid
          )
      end

      assert OnlineMiner.get_summary(pid).refusal_count == 3

      for i <- 4..12 do
        :ok =
          OnlineMiner.ingest(
            %{id: "e#{i}", activity: "refusal.#{i}", attributes: %{"run_id" => "r"}},
            pid
          )
      end

      assert OnlineMiner.get_summary(pid).refusal_count == 5

      recent = OnlineMiner.get_conformance(pid).recent_refusals |> Enum.map(& &1.activity)
      assert recent == for(i <- 12..8//-1, do: "refusal.#{i}")
    end

    test "per-run trace overflow is a counted drop; control run under cap is untouched" do
      {:ok, pid} =
        OnlineMiner.start_link(
          name: :"miner_#{System.unique_integer([:positive])}",
          max_trace_events_per_run: 4
        )

      for i <- 1..10 do
        :ok =
          OnlineMiner.ingest(
            %{id: "e#{i}", activity: "a#{i}", attributes: %{"run_id" => "big"}},
            pid
          )
      end

      for i <- 1..3 do
        :ok =
          OnlineMiner.ingest(
            %{id: "s#{i}", activity: "a", attributes: %{"run_id" => "small"}},
            pid
          )
      end

      summary = OnlineMiner.get_summary(pid)
      assert summary.dropped == 6
      assert summary.total_events == 7

      counts = OnlineMiner.get_fleet_status(pid) |> Map.new(&{&1.run_id, &1.event_count})
      assert counts == %{"big" => 4, "small" => 3}
    end

    test "per-run agent overflow is a counted drop; known agents still accepted" do
      {:ok, pid} =
        OnlineMiner.start_link(
          name: :"miner_#{System.unique_integer([:positive])}",
          max_agents_per_run: 2
        )

      ing = fn agent ->
        OnlineMiner.ingest(
          %{
            id: "e#{System.unique_integer([:positive])}",
            activity: "a",
            attributes: %{"run_id" => "r", "agent_id" => agent}
          },
          pid
        )
      end

      Enum.each(["a1", "a2", "a3", "a4", "a1"], ing)

      summary = OnlineMiner.get_summary(pid)
      assert summary.dropped == 2
      assert summary.total_agents == 2
      assert summary.total_events == 3
    end

    test "ends track each run's last activity" do
      {:ok, pid} = OnlineMiner.start_link(name: :"miner_#{System.unique_integer([:positive])}")

      for {act, run} <- [{"x", "r1"}, {"y", "r1"}, {"x", "r2"}] do
        :ok =
          OnlineMiner.ingest(
            %{
              id: "e#{System.unique_integer([:positive])}",
              activity: act,
              attributes: %{"run_id" => run}
            },
            pid
          )
      end

      assert OnlineMiner.get_dfg(pid).ends == %{"x" => 1, "y" => 1}
    end

    test "reset preserves subscriber and canonical_flow" do
      test_pid = self()

      {:ok, pid} =
        OnlineMiner.start_link(
          name: :"miner_#{System.unique_integer([:positive])}",
          canonical_flow: ["x", "y"],
          subscriber: fn type, _ -> send(test_pid, {:sub, type}) end
        )

      :ok = OnlineMiner.reset(pid)
      :ok = OnlineMiner.ingest(%{id: "e1", activity: "x", attributes: %{"run_id" => "r"}}, pid)

      assert_receive {:sub, :event}
      assert OnlineMiner.get_conformance(pid).canonical_flow == ["x", "y"]
    end
  end

  describe "Incremental" do
    test "cases are capped with LRU eviction and evicted ends are kept" do
      events = for i <- 1..50, do: ev(i, "case#{i}")
      state = Incremental.from_events(events, max_cases: 10)

      assert map_size(state.last_activity) <= 10
      assert state.evicted == 40

      assert Map.keys(state.last_activity) |> Enum.sort() ==
               for(i <- 41..50, do: "case#{i}") |> Enum.sort()

      assert state.ends == %{"a" => 50}
    end

    test "touching a case refreshes its recency" do
      state =
        Enum.reduce(
          [ev(1, "x"), ev(2, "y"), ev(3, "z"), ev(4, "x"), ev(5, "w")],
          Incremental.new(max_cases: 3),
          &Incremental.update(&2, &1)
        )

      assert state.last_activity |> Map.keys() |> Enum.sort() == ["w", "x", "z"]
    end

    test "edges are capped" do
      events = for i <- 1..20, do: ev(i, "c", "act#{i}")
      state = Incremental.from_events(events, max_edges: 5)
      assert map_size(state.edges) <= 5
      assert state.dropped_edges == 14
    end
  end

  describe "CallLog" do
    setup do
      prev = Application.get_env(:ex4pm, :call_log_cap)
      Application.put_env(:ex4pm, :call_log_cap, 10)
      CallLog.clear()

      on_exit(fn ->
        if prev,
          do: Application.put_env(:ex4pm, :call_log_cap, prev),
          else: Application.delete_env(:ex4pm, :call_log_cap)

        CallLog.clear()
      end)
    end

    test "rows never exceed cap after cap+N calls; newest survive" do
      for i <- 1..35, do: CallLog.wrap(:beam, "op#{i}", "d#{i}", fn -> {:ok, i} end)
      :ok = CallLog.trim_now()

      acts = CallLog.events() |> Enum.map(fn env -> hd(env["events"])["activity"] end)
      assert length(acts) <= 10
      assert List.last(acts) == "engine.beam.op35"
      assert hd(acts) == "engine.beam.op26"
    end

    test "events/0 excludes the note row and returns only the newest cap rows" do
      for i <- 1..4 do
        CallLog.wrap(:beam, "op#{i}", "d#{i}", [call_log_ingest: :no_such_miner_proc], fn ->
          {:ok, i}
        end)
      end

      assert CallLog.last_note() != nil
      acts = CallLog.events() |> Enum.map(fn env -> hd(env["events"])["activity"] end)
      assert acts == for(i <- 1..4, do: "engine.beam.op#{i}")

      for i <- 5..30, do: CallLog.wrap(:beam, "op#{i}", "d#{i}", fn -> {:ok, i} end)
      assert length(CallLog.events()) <= 10

      assert List.last(CallLog.events())["events"] |> hd() |> Map.fetch!("activity") ==
               "engine.beam.op30"
    end

    test "default cap is 10_000" do
      Application.delete_env(:ex4pm, :call_log_cap)
      assert CallLog.cap() == 10_000
    end
  end

  describe "Admission cache" do
    @artifact Path.expand("../priv/wasm4pm/wasm4pm_ex4pm_bindings.wasm", __DIR__)

    setup do
      prev = Application.get_env(:ex4pm, :wasm_admission_cache_cap)
      Application.put_env(:ex4pm, :wasm_admission_cache_cap, 2)
      Admission.purge_cache()

      on_exit(fn ->
        if prev,
          do: Application.put_env(:ex4pm, :wasm_admission_cache_cap, prev),
          else: Application.delete_env(:ex4pm, :wasm_admission_cache_cap)

        Admission.purge_cache()
      end)
    end

    test "distinct cached admissions stay <= cap; most recent stays cached" do
      bytes = File.read!(@artifact)
      {alloc, _free, _dealloc} = Admission.allocator_exports()

      required_sets = [["memory"], [alloc], ["memory", alloc]]

      for req <- required_sets do
        assert {:ok, _} =
                 Admission.admit(bytes, expected_sha256: :unpinned, required_exports: req)

        assert Admission.cache_size() <= 2
      end

      assert Admission.cache_size() == 2

      # most recent entry is a cache hit: same compiled module term returned twice
      {:ok, a} =
        Admission.admit(bytes, expected_sha256: :unpinned, required_exports: ["memory", alloc])

      {:ok, b} =
        Admission.admit(bytes, expected_sha256: :unpinned, required_exports: ["memory", alloc])

      assert a == b
      assert Admission.cache_size() == 2

      # eviction uses :ets, never :persistent_term
      pt_keys =
        for {k, _} <- :persistent_term.get(),
            match?({Admission, _, _, _}, k) or k == {Admission, :admitted_order},
            do: k

      assert pt_keys == []
    end

    test "purge_cache empties the cache and a fresh admit repopulates it" do
      bytes = File.read!(@artifact)

      assert {:ok, _} =
               Admission.admit(bytes, expected_sha256: :unpinned, required_exports: ["memory"])

      assert Admission.cache_size() == 1

      assert :ok = Admission.purge_cache()
      assert Admission.cache_size() == 0

      assert {:ok, _} =
               Admission.admit(bytes, expected_sha256: :unpinned, required_exports: ["memory"])

      assert Admission.cache_size() == 1
    end
  end
end
