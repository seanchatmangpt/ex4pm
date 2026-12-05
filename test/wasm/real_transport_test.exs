defmodule Ex4pmEngine.Wasm.RealTransportTest do
  @moduledoc """
  Real, no-mock proof that `Ex4pmEngine.Wasm.RealTransport` actually drives
  the compiled `wasm4pm-ex4pm-bindings` WASM artifact through a real
  `Wasmex` instance -- alloc, write, call, read, free, all against real
  linear memory -- rather than a fixture closure.

  Artifact location: `Ex4pm.Test.WasmArtifact.path/0` (EX4PM_WASM_ARTIFACT, app env,
  bundled priv, then local build fallbacks). When the artifact is absent:

    * `EX4PM_WASM_REQUIRED=1` -> every test FAILS (a vacuous pass is a
      defect; `scripts/falsify-wasm-e2e.sh` sets this).
    * unset -> a named, visible module-level skip (not a silent pass).
  """
  use ExUnit.Case, async: true

  alias Ex4pmEngine.Wasm.RealTransport

  @artifact_path Ex4pm.Test.WasmArtifact.path()
  # Absent artifact: named module-level skip; EX4PM_WASM_REQUIRED=1 makes
  # skip_reason/0 raise, so absence fails instead of passing vacuously.
  if reason = Ex4pm.Test.WasmArtifact.skip_reason() do
    @moduletag skip: reason
  end

  setup do
    # Digest pin: EX4PM_WASM_SHA256 or the artifact's own sha256 (this test proves
    # the ABI transport; provenance pinning is Admission's own court).
    pin = Ex4pm.Test.WasmArtifact.pin()

    start_opts = [expected_sha256: pin]

    case RealTransport.start(@artifact_path, start_opts) do
      {:ok, instance} ->
        {:ok, instance: instance}

      {:error, reason} ->
        flunk("REFUSED_ARTIFACT_UNLOADABLE: #{@artifact_path}: #{inspect(reason)}")
    end
  end

  test "irregular and missing artifact paths are typed refusals, not raises" do
    assert {:error, %Ex4pm.Refusal{code: :non_regular_file_refused}} =
             RealTransport.start(System.tmp_dir!(), expected_sha256: :unpinned)

    assert {:error, %Ex4pm.Refusal{code: :file_read_failed}} =
             RealTransport.start("/nonexistent/ex4pm.wasm", expected_sha256: :unpinned)
  end

  @tag :real_wasm
  test "discover_v1 runs for real against real linear memory and returns the real directly-follows graph",
       %{instance: instance} do
    request = %{"traces" => [["a", "b", "c"], ["a", "b"]]}

    assert {:ok, response} = RealTransport.call(instance, "wasm4pm_ex4pm_discover_v1", request)

    assert %{"result" => %{"activities" => activities, "edges" => edges}, "digest" => digest} =
             response

    assert is_binary(digest)
    assert Enum.sort(activities) == ["a", "b", "c"]

    ab = Enum.find(edges, &(&1["from"] == "a" and &1["to"] == "b"))
    bc = Enum.find(edges, &(&1["from"] == "b" and &1["to"] == "c"))
    assert ab["freq"] == 2
    assert bc["freq"] == 1
  end

  @tag :real_wasm
  test "conform_v1 runs for real and returns the real directly-follows fitness", %{
    instance: instance
  } do
    request = %{
      "traces" => [["a", "b"], ["a", "c"]],
      "model_edges" => [%{"from" => "a", "to" => "b"}]
    }

    assert {:ok, response} = RealTransport.call(instance, "wasm4pm_ex4pm_conform_v1", request)
    assert %{"result" => %{"fit_traces" => 1, "total_traces" => 2}} = response
  end

  @tag :real_wasm
  test "discover_replay_v1 real-replays and agrees with the real direct recompute", %{
    instance: instance
  } do
    request = %{"traces" => [["a", "b", "c"]]}

    assert {:ok, true} =
             RealTransport.replay(instance, "wasm4pm_ex4pm_discover_replay_v1", request)
  end

  @tag :real_wasm
  test "default_transport/2 produces the {:ok, response, identity} shape Ex4pmEngine.Wasm.Adapter expects, skipping replay by default and verifying on verify_replay: true",
       %{instance: instance} do
    transport =
      RealTransport.default_transport(instance, %{
        export_name: "wasm4pm_ex4pm_discover_v1",
        replay_export_name: "wasm4pm_ex4pm_discover_replay_v1",
        algorithm_id: :discover,
        protocol: Ex4pmEngine.Wasm.Adapter.protocol(),
        wasm4pm_source_sha: Ex4pmEngine.Wasm.Adapter.wasm4pm_source_sha()
      })

    assert {:ok, response, identity} = transport.(%{"traces" => [["a", "b"]]}, [])
    assert %{"standing" => "ALIVE", "result" => %{"activities" => _, "edges" => _}} = response

    assert %{
             "schema" => _,
             "algorithm_id" => "discover",
             "wasm_export" => "wasm4pm_ex4pm_discover_v1"
           } =
             response["receipt"]

    assert identity.observed == true
    assert identity.replay_verified == false
    assert String.starts_with?(identity.wasm_sha256, "sha256:")

    assert {:ok, _response, verified_identity} =
             transport.(%{"traces" => [["a", "b"]]}, verify_replay: true)

    assert verified_identity.observed == true
    assert verified_identity.replay_verified == true
  end

  @tag :real_wasm
  test "the real transport drives Ex4pmEngine.Wasm.Discover.execute/3 to a genuine :alive standing end-to-end",
       %{instance: instance} do
    transport =
      RealTransport.default_transport(instance, %{
        export_name: "wasm4pm_ex4pm_discover_v1",
        replay_export_name: "wasm4pm_ex4pm_discover_replay_v1",
        algorithm_id: :discover,
        protocol: Ex4pmEngine.Wasm.Adapter.protocol(),
        wasm4pm_source_sha: Ex4pmEngine.Wasm.Adapter.wasm4pm_source_sha()
      })

    assert {:ok, result} =
             Ex4pmEngine.Wasm.Discover.execute(:discover, %{traces: [["a", "b", "c"]]},
               discover_wasm_fun: transport
             )

    assert result.standing == :alive
    assert result.evidence.replay_verified == false
    assert result.value["activities"] == ["a", "b", "c"]

    assert {:ok, verified} =
             Ex4pmEngine.Wasm.Discover.execute(:discover, %{traces: [["a", "b", "c"]]},
               discover_wasm_fun: transport,
               verify_replay: true
             )

    assert verified.standing == :alive
    assert verified.evidence.replay_verified == true
  end

  @tag :real_wasm
  test "opts[:timeout] reaches the real Wasmex call: timeout 0 yields a typed :call_timeout refusal, and the instance stays usable",
       %{instance: instance} do
    request = %{"traces" => [["a", "b", "c"], ["a", "b"]]}

    assert {:error, %Ex4pm.Refusal{code: :call_timeout}} =
             RealTransport.call(instance, "wasm4pm_ex4pm_discover_v1", request, timeout: 0)

    assert {:error, %Ex4pm.Refusal{code: :call_timeout}} =
             RealTransport.replay(instance, "wasm4pm_ex4pm_discover_replay_v1", request,
               timeout: 0
             )

    # Same instance, default timeout: still a real, correct answer.
    assert {:ok, %{"result" => %{"activities" => _}}} =
             RealTransport.call(instance, "wasm4pm_ex4pm_discover_v1", request)
  end

  @tag :real_wasm
  test "default_transport/2 forwards execute/3 opts[:timeout] to the real wasm calls", %{
    instance: instance
  } do
    transport =
      RealTransport.default_transport(instance, %{
        export_name: "wasm4pm_ex4pm_discover_v1",
        replay_export_name: "wasm4pm_ex4pm_discover_replay_v1",
        algorithm_id: :discover,
        protocol: Ex4pmEngine.Wasm.Adapter.protocol(),
        wasm4pm_source_sha: Ex4pmEngine.Wasm.Adapter.wasm4pm_source_sha()
      })

    request = %{"traces" => [["a", "b"]]}

    assert {:error, %Ex4pm.Refusal{code: :call_timeout}} = transport.(request, timeout: 0)
    assert {:ok, _response, %{replay_verified: false}} = transport.(request, [])
    assert {:ok, _response, %{replay_verified: true}} = transport.(request, verify_replay: true)
  end
end
