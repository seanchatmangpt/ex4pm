defmodule Ex4pm.EnginePlanlawTest do
  use ExUnit.Case, async: false

  alias Ex4pm.Engine
  alias Ex4pm.Engine.{Planlaw, Result}
  alias Ex4pm.Refusal
  alias Ex4pmEngine.Decomposition.WFNetToPOWL
  alias Ex4pmEngine.POWL.Node
  alias Ex4pmEngine.Wasm.Admission
  alias Ex4pmEngine.WorkflowNet

  describe "Ex4pm.Engine.Planlaw zero-import Ring-0 WASM admission & execution" do
    test "admits priv/planlaw/planlaw_wasm.wasm with zero imports and executes planlaw_abi_version + planlaw_exec" do
      assert Planlaw.id() == :planlaw
      assert Planlaw.supports?(:planlaw_abi_version, [])
      assert Planlaw.supports?(:planlaw_exec, [])
      refute Planlaw.supports?(:plan, [])
      assert Planlaw.supports?(:plan, engine: :planlaw)
      assert Planlaw.available?()

      assert {:ok, admitted} = Planlaw.admit()
      assert admitted.allowlist == []
      assert admitted.sha256 == "sha256:" <> Planlaw.default_sha256()

      assert {:ok, abi_ver} = Planlaw.abi_version()
      assert is_integer(abi_ver) and abi_ver >= 1

      assert {:ok, %Result{} = res} =
               Engine.execute(:planlaw_abi_version, nil, engine: :planlaw)

      assert res.engine == :planlaw
      assert res.standing == :alive
      assert res.value == %{abi_version: abi_ver}
      assert res.evidence.executed == true
      assert res.evidence.import_count == 0
      assert res.evidence.wasm_sha256 == "sha256:" <> Planlaw.default_sha256()

      # Real binary slice-v1 invocation against planlaw_exec (malformed slice produces structured refusal bytes)
      assert {:ok, out_bytes} = Planlaw.exec_slice(<<0, 1, 2, 3>>)
      assert is_binary(out_bytes)
      assert byte_size(out_bytes) > 0
    end

    test "leaves priv/ferroplan/ferroplan_wasm.wasm untouched and refuses WASI imports under zero-import allowlist" do
      ferro_path = Path.expand("../priv/ferroplan/ferroplan_wasm.wasm", __DIR__)
      ferro_bytes = File.read!(ferro_path)
      ferro_sha = :crypto.hash(:sha256, ferro_bytes) |> Base.encode16(case: :lower)
      assert String.starts_with?(ferro_sha, "088d9c3b")

      # Red Witness: WASI ferroplan binary fails zero-import admission
      assert {:error, %Refusal{code: :wasm_import_surface_mismatch}} =
               Admission.admit(ferro_bytes,
                 expected_sha256: :unpinned,
                 import_allowlist: [],
                 required_exports: Planlaw.required_exports()
               )
    end

    test "Red Witness: refuses 1-byte tampered planlaw_wasm.wasm under digest pin" do
      bytes = File.read!(Planlaw.default_artifact_path())
      <<first, rest::binary>> = bytes
      tampered = <<Bitwise.bxor(first, 0xFF), rest::binary>>

      assert {:error, %Refusal{code: :wasm_digest_mismatch}} =
               Admission.admit(tampered,
                 expected_sha256: Planlaw.default_sha256(),
                 import_allowlist: [],
                 required_exports: Planlaw.required_exports()
               )
    end
  end

  describe "WFNetToPOWL 0xE890 fail-closed refusal (silent partition_mg fallback deleted)" do
    test "Red Witness: refuses non-marked-graph net failing ChoiceGraph.new with {:error, :\"0xE890\"}" do
      # Non-marked-graph net (p_in has 2 output transitions) where dead branch t_dead
      # has no path to sink_place, causing ChoiceGraph.new to fail connectivity.
      bad_net = %WorkflowNet{
        id: "non_separable_dead_branch",
        places: %{
          "p_in" => %WorkflowNet.Place{id: "p_in"},
          "p_dead" => %WorkflowNet.Place{id: "p_dead"},
          "p_out" => %WorkflowNet.Place{id: "p_out"}
        },
        transitions: %{
          "t_ok" => %WorkflowNet.Transition{id: "t_ok", label: "Ok"},
          "t_dead" => %WorkflowNet.Transition{id: "t_dead", label: "Dead"}
        },
        arcs: [
          {"p_in", "t_ok"},
          {"t_ok", "p_out"},
          {"p_in", "t_dead"},
          {"t_dead", "p_dead"}
        ],
        source_place: "p_in",
        sink_place: "p_out"
      }

      assert {:error, :"0xE890"} = WFNetToPOWL.convert(bad_net)
    end

    test "Green Witness: decomposes valid State Machine exclusive-choice net into ChoiceGraph" do
      sm_net = %WorkflowNet{
        id: "valid_sm_choice",
        places: %{
          "p_in" => %WorkflowNet.Place{id: "p_in"},
          "p_out" => %WorkflowNet.Place{id: "p_out"}
        },
        transitions: %{
          "t_a" => %WorkflowNet.Transition{id: "t_a", label: "BranchA"},
          "t_b" => %WorkflowNet.Transition{id: "t_b", label: "BranchB"}
        },
        arcs: [
          {"p_in", "t_a"},
          {"t_a", "p_out"},
          {"p_in", "t_b"},
          {"t_b", "p_out"}
        ],
        source_place: "p_in",
        sink_place: "p_out"
      }

      assert {:ok, %Node{operator: :choice_graph, children: children}} =
               WFNetToPOWL.convert(sm_net)

      assert length(children) == 2
    end

    test "Red Witness: refuses PT/TP-handle cross-cutting concurrency+choice net with {:error, :\"0xE890\"}" do
      # Neither a Marked Graph (p1 has 2 outputs, p3 has 2 inputs)
      # nor a State Machine (s has 2 outputs, j has 2 inputs).
      pt_tp_net = %WorkflowNet{
        id: "non_separable_pt_tp_handle",
        places: %{
          "p0" => %WorkflowNet.Place{id: "p0"},
          "p1" => %WorkflowNet.Place{id: "p1"},
          "p2" => %WorkflowNet.Place{id: "p2"},
          "p3" => %WorkflowNet.Place{id: "p3"},
          "p5" => %WorkflowNet.Place{id: "p5"},
          "p6" => %WorkflowNet.Place{id: "p6"}
        },
        transitions: %{
          "s" => %WorkflowNet.Transition{id: "s", label: "Split"},
          "x" => %WorkflowNet.Transition{id: "x", label: "X"},
          "z" => %WorkflowNet.Transition{id: "z", label: "Z"},
          "y" => %WorkflowNet.Transition{id: "y", label: "Y"},
          "j" => %WorkflowNet.Transition{id: "j", label: "Join"}
        },
        arcs: [
          {"p0", "s"},
          {"s", "p1"},
          {"s", "p2"},
          {"p1", "x"},
          {"x", "p3"},
          {"p1", "z"},
          {"z", "p3"},
          {"p2", "y"},
          {"y", "p5"},
          {"p3", "j"},
          {"p5", "j"},
          {"j", "p6"}
        ],
        source_place: "p0",
        sink_place: "p6"
      }

      assert {:error, :"0xE890"} = WFNetToPOWL.convert(pt_tp_net)
    end

    test "Red Witness: refuses cyclic Marked Graph net with {:error, :\"0xE890\"}" do
      cyclic_mg = %WorkflowNet{
        id: "cyclic_marked_graph",
        places: %{
          "p_in" => %WorkflowNet.Place{id: "p_in"},
          "p1" => %WorkflowNet.Place{id: "p1"},
          "p2" => %WorkflowNet.Place{id: "p2"},
          "p_out" => %WorkflowNet.Place{id: "p_out"}
        },
        transitions: %{
          "t1" => %WorkflowNet.Transition{id: "t1", label: "Step1"},
          "t2" => %WorkflowNet.Transition{id: "t2", label: "Step2"}
        },
        arcs: [
          {"p_in", "t1"},
          {"t1", "p1"},
          {"p1", "t2"},
          {"t2", "p2"},
          {"p2", "t1"},
          {"t2", "p_out"}
        ],
        source_place: "p_in",
        sink_place: "p_out"
      }

      assert {:error, :"0xE890"} = WFNetToPOWL.convert(cyclic_mg)
    end
  end
end
