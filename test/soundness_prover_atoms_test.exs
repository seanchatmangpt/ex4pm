defmodule Ex4pm.SoundnessProverAtomsTest do
  use ExUnit.Case, async: false

  alias Ex4pmEngine.SoundnessProver
  alias Ex4pmEngine.WorkflowNet
  alias Ex4pmEngine.WorkflowNet.{Arc, Place, Transition}

  @slack 50

  setup do
    if pid = Process.whereis(Ex4pmEngine.Wasm.Host), do: :sys.get_state(pid)
    :ok
  end

  test "hostile transition ids stay binaries and do not grow the atom table" do
    warmup = %WorkflowNet{
      places: %{"p_in" => %Place{id: "p_in"}, "p_out" => %Place{id: "p_out"}},
      transitions: %{"warmup_t" => %Transition{id: "warmup_t", label: "a"}},
      arcs: [%Arc{source: "p_in", target: "warmup_t"}, %Arc{source: "warmup_t", target: "p_out"}],
      source_place: "p_in",
      sink_place: "p_out"
    }

    assert SoundnessProver.verify_soundness(warmup).sound?

    tag = Integer.to_string(System.unique_integer([:positive]))
    before = :erlang.system_info(:atom_count)

    for i <- 1..1_000 do
      t_id = "hostile_t_#{tag}_#{i}"

      net = %WorkflowNet{
        places: %{"p_in" => %Place{id: "p_in"}, "p_out" => %Place{id: "p_out"}},
        transitions: %{t_id => %Transition{id: t_id, label: "a"}},
        arcs: [%Arc{source: "p_in", target: t_id}, %Arc{source: t_id, target: "p_out"}],
        source_place: "p_in",
        sink_place: "p_out"
      }

      report = SoundnessProver.verify_soundness(net)
      assert report.sound?
      assert report.dead_transitions == []
    end

    assert :erlang.system_info(:atom_count) - before <= @slack
  end
end
