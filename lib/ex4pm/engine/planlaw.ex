defmodule Ex4pm.Engine.Planlaw do
  @moduledoc """
  Zero-import `planlaw_wasm.wasm` (`wasm32-unknown-unknown`) Ring-0 planning and
  POWL 2.0 verification engine mounted via `Ex4pmEngine.Wasm.Admission.admit/2`.

  Coexists alongside `Ex4pm.Engine.Ferroplan` (`priv/ferroplan/ferroplan_wasm.wasm`,
  WASI JSON PDDL3 sessions) without overwriting it. Every invocation verifies the
  pinned SHA-256 digest, enforces `import_allowlist: []` (zero host imports),
  checks all 11 binary slice-v1 / AoD exports, and executes inside a real
  `Wasmex` instance.
  """

  @behaviour Ex4pm.Engine

  alias Ex4pm.Core.BoundedFile
  alias Ex4pm.Engine.Result
  alias Ex4pm.Refusal
  alias Ex4pmEngine.Wasm.Admission

  @default_sha256 "2636b22553875871d8862edd9e1ef302115476a4f5511e3d20fc344d38543056"

  @required_exports [
    "memory",
    "planlaw_abi_version",
    "planlaw_alloc",
    "planlaw_free",
    "planlaw_set_seed",
    "planlaw_set_tick",
    "planlaw_exec",
    "planlaw_seal",
    "planlaw_alloc_aod",
    "planlaw_free_aod",
    "planlaw_execute_aod"
  ]

  @explicit_ops [
    :planlaw_abi_version,
    :planlaw_exec,
    :planlaw_seal,
    :planlaw_execute_aod
  ]

  @default_fuel 10_000_000
  @default_timeout 15_000

  @doc "Pinned SHA-256 hex digest of `priv/planlaw/planlaw_wasm.wasm`."
  @spec default_sha256() :: String.t()
  def default_sha256, do: @default_sha256

  @doc "Required zero-import WASM exports for `planlaw_wasm.wasm`."
  @spec required_exports() :: [String.t()]
  def required_exports, do: @required_exports

  @doc "Default artifact path under `:ex4pm`'s `priv/planlaw/`."
  @spec default_artifact_path() :: String.t()
  def default_artifact_path do
    case :code.priv_dir(:ex4pm) do
      {:error, _} -> Path.expand("../../../priv/planlaw/planlaw_wasm.wasm", __DIR__)
      priv -> Path.join([List.to_string(priv), "planlaw", "planlaw_wasm.wasm"])
    end
  end

  @doc "Admits `planlaw_wasm.wasm` bytes via `Ex4pmEngine.Wasm.Admission.admit/2` with `import_allowlist: []`."
  @spec admit(keyword()) :: {:ok, Admission.admitted()} | {:error, Refusal.t()}
  def admit(opts \\ []) when is_list(opts) do
    path = Keyword.get(opts, :planlaw_artifact, default_artifact_path())
    expected = Keyword.get(opts, :planlaw_expected_sha256, @default_sha256)

    with {:ok, bytes} <- BoundedFile.read(path) do
      Admission.admit(bytes,
        expected_sha256: expected,
        import_allowlist: [],
        required_exports: @required_exports
      )
    end
  end

  @impl true
  def id, do: :planlaw

  @impl true
  def supports?(op, _opts) when op in @explicit_ops, do: true

  def supports?(op, opts) when op in [:plan, :verify_powl] do
    Keyword.get(opts, :engine) == :planlaw
  end

  def supports?(_op, _opts), do: false

  @impl true
  def available?(opts \\ []) do
    case admit(opts) do
      {:ok, _} -> true
      {:error, _} -> false
    end
  end

  @impl true
  def execute(operation, subject, opts \\ []) do
    cond do
      not supports?(operation, Keyword.put_new(opts, :engine, :planlaw)) ->
        {:error,
         Refusal.new(:planlaw_unsupported_operation, "planlaw engine does not support operation",
           details: %{operation: operation}
         )}

      operation == :planlaw_abi_version ->
        with {:ok, admitted} <- admit(opts),
             {:ok, abi_ver} <- call_abi_version(admitted, opts) do
          {:ok,
           %Result{
             engine: :planlaw,
             operation: operation,
             algorithm: :planlaw_slice_v1,
             subject_hash: subject_hash(subject),
             standing: :alive,
             value: %{abi_version: abi_ver},
             evidence: %{
               executed: true,
               wasm_sha256: admitted.sha256,
               import_count: length(admitted.allowlist),
               abi_version: abi_ver
             }
           }}
        end

      operation in [:planlaw_exec, :planlaw_seal, :planlaw_execute_aod, :plan, :verify_powl] ->
        if is_binary(subject) do
          export_fn =
            case operation do
              :planlaw_seal -> "planlaw_seal"
              :planlaw_execute_aod -> "planlaw_execute_aod"
              _ -> "planlaw_exec"
            end

          with {:ok, admitted} <- admit(opts),
               {:ok, out_bytes, abi_ver} <- call_slice_op(admitted, export_fn, subject, opts) do
            {:ok,
             %Result{
               engine: :planlaw,
               operation: operation,
               algorithm: :planlaw_slice_v1,
               subject_hash: subject_hash(subject),
               standing: :alive,
               value: %{output_bytes: out_bytes, byte_size: byte_size(out_bytes)},
               evidence: %{
                 executed: true,
                 wasm_sha256: admitted.sha256,
                 import_count: length(admitted.allowlist),
                 abi_version: abi_ver,
                 export: export_fn
               }
             }}
          end
        else
          {:error,
           Refusal.new(:planlaw_bad_input, "planlaw binary slice-v1 op requires binary input",
             details: %{operation: operation}
           )}
        end
    end
  end

  @doc "Queries `planlaw_abi_version()` on the admitted zero-import WASM module."
  @spec abi_version(keyword()) :: {:ok, non_neg_integer()} | {:error, term()}
  def abi_version(opts \\ []) do
    with {:ok, admitted} <- admit(opts) do
      call_abi_version(admitted, opts)
    end
  end

  @doc "Executes a raw binary slice-v1 payload via `planlaw_exec` on the admitted WASM module."
  @spec exec_slice(binary(), keyword()) :: {:ok, binary()} | {:error, term()}
  def exec_slice(payload, opts \\ []) when is_binary(payload) do
    with {:ok, admitted} <- admit(opts),
         {:ok, out_bytes, _abi_ver} <- call_slice_op(admitted, "planlaw_exec", payload, opts) do
      {:ok, out_bytes}
    end
  end

  defp call_abi_version(admitted, opts) do
    timeout = Keyword.get(opts, :timeout, @default_timeout)

    with_instance(admitted, fn pid ->
      case Wasmex.call_function(pid, "planlaw_abi_version", [], timeout) do
        {:ok, [ver]} when is_integer(ver) -> {:ok, ver}
        {:error, reason} -> {:error, Refusal.new(:planlaw_wasm_trap, inspect(reason))}
      end
    end)
  end

  defp call_slice_op(admitted, export_fn, payload, opts) do
    timeout = Keyword.get(opts, :timeout, @default_timeout)
    fuel = Keyword.get(opts, :fuel, @default_fuel)
    len = byte_size(payload)

    with_instance(admitted, fn pid ->
      with {:ok, [abi_ver]} <- Wasmex.call_function(pid, "planlaw_abi_version", [], timeout),
           {:ok, store} <- Wasmex.store(pid),
           {:ok, memory} <- Wasmex.memory(pid),
           alloc_fn = if(export_fn == "planlaw_execute_aod", do: "planlaw_alloc_aod", else: "planlaw_alloc"),
           free_fn = if(export_fn == "planlaw_execute_aod", do: "planlaw_free_aod", else: "planlaw_free"),
           {:ok, [in_ptr]} <- Wasmex.call_function(pid, alloc_fn, [len], timeout),
           :ok <- write_if_nonempty(store, memory, in_ptr, payload),
           {:ok, [packed]} <- Wasmex.call_function(pid, export_fn, [in_ptr, len, fuel], timeout) do
        _ = Wasmex.call_function(pid, free_fn, [in_ptr, len], timeout)
        u64 = Bitwise.band(packed, 0xFFFF_FFFF_FFFF_FFFF)
        out_ptr = Bitwise.bsr(u64, 32)
        out_len = Bitwise.band(u64, 0xFFFF_FFFF)

        out_bytes =
          if out_ptr > 0 and out_len > 0 do
            case Wasmex.Memory.read_binary(store, memory, out_ptr, out_len) do
              {:ok, bin} ->
                _ = Wasmex.call_function(pid, "planlaw_free", [out_ptr, out_len], timeout)
                bin

              bin when is_binary(bin) ->
                _ = Wasmex.call_function(pid, "planlaw_free", [out_ptr, out_len], timeout)
                bin

              _ ->
                <<>>
            end
          else
            <<>>
          end

        {:ok, out_bytes, abi_ver}
      else
        {:error, reason} -> {:error, Refusal.new(:planlaw_wasm_trap, inspect(reason))}
      end
    end)
  end

  defp write_if_nonempty(_store, _memory, _ptr, <<>>), do: :ok

  defp write_if_nonempty(store, memory, ptr, bytes) do
    Wasmex.Memory.write_binary(store, memory, ptr, bytes)
  end

  defp with_instance(admitted, fun) do
    with {:ok, store} <- Wasmex.Store.new(nil, admitted.engine),
         {:ok, pid} <- Wasmex.start_link(%{store: store, module: admitted.module, imports: %{}}) do
      try do
        fun.(pid)
      after
        if Process.alive?(pid) do
          try do
            GenServer.stop(pid, :normal, 5_000)
          catch
            :exit, _ -> :ok
          end
        end
      end
    end
  end

  defp subject_hash(bin) when is_binary(bin) do
    "sha512:" <> (:crypto.hash(:sha512, bin) |> Base.encode16(case: :lower))
  end

  defp subject_hash(term) do
    "sha512:" <> (:crypto.hash(:sha512, :erlang.term_to_binary(term)) |> Base.encode16(case: :lower))
  end
end
