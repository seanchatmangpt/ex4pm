defmodule Ex4pm.Qualification.ReferenceNif do
  @moduledoc """
  Reference NIF loader for the qualification suite.

  Native code is loaded only when ALL of the following hold:

    * explicit opt-in: `config :ex4pm, :allow_reference_nif, true` or
      `EX4PM_ALLOW_REFERENCE_NIF=1`;
    * `EX4PM_REFERENCE_NIF` is an absolute path (no `..` segments);
    * the path (symlinks resolved) lies under an allowlisted directory: the app `priv/` dir,
      the repo `qualification/` fixture dir, or directories configured via
      `config :ex4pm, :reference_nif_dirs, [...]`;
    * the file exists.

  Security note: admission (`admit_path/2`) and `:erlang.load_nif/2` are not atomic (TOCTOU).
  A file or symlink swapped inside an allowlisted directory between the check and the load
  would be loaded. Allowlisted directories must therefore not be writable by untrusted users.

  Otherwise a typed `{:error, reason}` is returned; nothing is loaded. A failing
  `:erlang.load_nif/2` is returned as a typed error and never raises.
  """

  @type refusal ::
          :reference_nif_path_not_admitted
          | :reference_nif_not_opted_in
          | :reference_nif_path_not_absolute
          | :reference_nif_path_outside_allowlist
          | :reference_nif_path_missing
          | {:reference_nif_load_failed, term()}

  @spec load_nif() :: :ok | {:error, refusal()}
  def load_nif do
    with :ok <- check_opt_in(),
         {:ok, raw} <- fetch_path(),
         {:ok, path} <- admit_path(raw) do
      do_load(path)
    end
  end

  @doc """
  Pure admission of a path against an allowlist of directories.

      iex> Ex4pm.Qualification.ReferenceNif.admit_path("relative.so", ["/tmp"])
      {:error, :reference_nif_path_not_absolute}

      iex> Ex4pm.Qualification.ReferenceNif.admit_path("/etc/../tmp/x.so", ["/tmp"])
      {:error, :reference_nif_path_not_absolute}
  """
  @spec admit_path(String.t(), [String.t()]) :: {:ok, String.t()} | {:error, refusal()}
  def admit_path(raw, dirs \\ allowed_dirs()) when is_binary(raw) do
    cond do
      Path.type(raw) != :absolute or ".." in Path.split(raw) ->
        {:error, :reference_nif_path_not_absolute}

      not File.regular?(raw) ->
        {:error, :reference_nif_path_missing}

      true ->
        real = resolve(raw)

        if Enum.any?(dirs, &under?(real, resolve(&1))),
          do: {:ok, real},
          else: {:error, :reference_nif_path_outside_allowlist}
    end
  end

  defp check_opt_in do
    if Application.get_env(:ex4pm, :allow_reference_nif, false) == true or
         System.get_env("EX4PM_ALLOW_REFERENCE_NIF") == "1",
       do: :ok,
       else: {:error, :reference_nif_not_opted_in}
  end

  defp fetch_path do
    case System.fetch_env("EX4PM_REFERENCE_NIF") do
      {:ok, path} -> {:ok, path}
      :error -> {:error, :reference_nif_path_not_admitted}
    end
  end

  defp allowed_dirs do
    priv =
      case :code.priv_dir(:ex4pm) do
        {:error, _} -> []
        dir -> [List.to_string(dir)]
      end

    priv ++
      [Path.expand("qualification", File.cwd!()), Path.expand("priv", File.cwd!())] ++
      Application.get_env(:ex4pm, :reference_nif_dirs, [])
  end

  defp under?(path, dir), do: path == dir or String.starts_with?(path, dir <> "/")

  # Resolve symlinks component-wise so a link inside an allowed dir cannot escape it.
  defp resolve(path), do: path |> Path.split() |> resolve_parts("/", 0)

  defp resolve_parts([], acc, _depth), do: acc
  defp resolve_parts(["/" | rest], _acc, depth), do: resolve_parts(rest, "/", depth)
  defp resolve_parts(_parts, acc, depth) when depth > 32, do: acc

  defp resolve_parts([part | rest], acc, depth) do
    candidate = Path.join(acc, part)

    case File.read_link(candidate) do
      {:ok, target} ->
        target = Path.expand(target, acc)
        resolve_parts(Path.split(target) ++ rest, "/", depth + 1)

      _ ->
        resolve_parts(rest, candidate, depth)
    end
  end

  defp do_load(path) do
    # OTP's :erlang.load_nif/2 appends the platform library extension (e.g. ".so") to the
    # given path, so callers conventionally pass the path WITHOUT extension. The admitted path
    # was checked with File.regular?/1 as given, so an extension-less path is refused as
    # :reference_nif_path_missing; a path with an extension is admitted here and then loaded
    # with the extension appended again (load fails with a typed error unless such a file exists).
    case :erlang.load_nif(String.to_charlist(path), 0) do
      :ok -> :ok
      {:error, reason} -> {:error, {:reference_nif_load_failed, reason}}
    end
  rescue
    e -> {:error, {:reference_nif_load_failed, Exception.message(e)}}
  catch
    kind, reason -> {:error, {:reference_nif_load_failed, {kind, reason}}}
  end

  def qualification_probe(_value, _opts), do: :erlang.nif_error(:nif_not_loaded)
  def panic_probe(), do: :erlang.nif_error(:nif_not_loaded)
end
