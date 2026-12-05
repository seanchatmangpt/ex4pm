defmodule Ex4pmEngine.InputCaps do
  @moduledoc """
  Configurable resource caps for user-supplied OCEL inputs.

  Defaults can be overridden via `config :ex4pm, :input_caps, max_bytes: ..,
  max_lines: .., max_distinct_keys: ..` or per call through the `:input_caps`
  option of the consuming function.

  Breaches are typed: `{:error, {:input_too_large, details}}` and
  `{:error, {:too_many_keys, table}}`.

  The distinct-key cap is checked before each insert, so concurrent writers may
  overshoot by at most the writer count; it bounds growth, it is not an exact limit.
  """

  @default_max_bytes 256 * 1024 * 1024
  @default_max_lines 5_000_000
  @default_max_keys 100_000

  @type caps :: %{
          max_bytes: pos_integer(),
          max_lines: pos_integer(),
          max_distinct_keys: pos_integer()
        }

  @doc "Resolves caps from per-call overrides, then app env, then defaults."
  @spec resolve(keyword()) :: caps()
  def resolve(overrides \\ []) do
    env = Application.get_env(:ex4pm, :input_caps, [])

    get = fn key, default ->
      Keyword.get(overrides, key, Keyword.get(env, key, default))
    end

    %{
      max_bytes: get.(:max_bytes, @default_max_bytes),
      max_lines: get.(:max_lines, @default_max_lines),
      max_distinct_keys: get.(:max_distinct_keys, @default_max_keys)
    }
  end

  @doc """
  Checks the file size against `max_bytes` before any streaming.

  iex> Ex4pmEngine.InputCaps.check_file("/nonexistent/ex4pm/file", %{max_bytes: 1})
  {:error, {:file_unreadable, :enoent}}
  """
  @spec check_file(Path.t(), %{max_bytes: non_neg_integer()}) ::
          :ok | {:error, {:input_too_large, map()} | {:file_unreadable, term()}}
  def check_file(path, %{max_bytes: max_bytes}) do
    case File.stat(path) do
      {:ok, %File.Stat{size: size}} when size > max_bytes ->
        {:error, {:input_too_large, %{kind: :bytes, size: size, max: max_bytes}}}

      {:ok, _} ->
        :ok

      {:error, reason} ->
        {:error, {:file_unreadable, reason}}
    end
  end

  @doc "Stream transform that throws `{:input_caps, {:input_too_large, ..}}` past `max_lines`."
  @spec limit_lines(Enumerable.t(), %{max_lines: non_neg_integer()}) :: Enumerable.t()
  def limit_lines(stream, %{max_lines: max_lines}) do
    Stream.transform(stream, 0, fn line, n ->
      if n >= max_lines,
        do: throw({:input_caps, {:input_too_large, %{kind: :lines, max: max_lines}}}),
        else: {[line], n + 1}
    end)
  end

  @doc "Throws `{:input_caps, {:too_many_keys, table}}` if inserting a new `key` would exceed the cap."
  @spec ensure_room(:ets.tid() | atom(), term(), non_neg_integer(), atom()) :: :ok
  def ensure_room(tab, key, max_keys, name) do
    if :ets.info(tab, :size) >= max_keys and not :ets.member(tab, key),
      do: throw({:input_caps, {:too_many_keys, name}}),
      else: :ok
  end

  @doc "Runs `fun`, converting a cap throw into `{:error, reason}`."
  @spec guard((-> result)) :: result | {:error, term()} when result: term()
  def guard(fun) do
    fun.()
  catch
    {:input_caps, reason} -> {:error, reason}
  end
end
