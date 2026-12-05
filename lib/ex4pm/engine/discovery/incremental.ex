defmodule Ex4pm.Engine.Discovery.Incremental do
  @moduledoc """
  Real incremental (streaming) directly-follows-graph discovery.

  Maintains a running DFG state and folds one new `%Ex4pm.Event{}` at a time via
  `update/2` — no reprocessing of prior events. Distinct from a "batch" discovery
  that re-scans the whole log on every call: this module's `update/2` performs
  O(1) amortized work per event (map updates only), and `from_events/1` is
  provided purely as a Chicago-style cross-check oracle (fold the batch list
  through the same `update/2` step function) so the incremental and batch paths
  are proven equivalent by construction, not by two independently written
  implementations that could silently drift.

  Events are correlated into per-case sequences via a caller-supplied case-id
  extractor (defaults to the event's first `object_id`, falling back to a single
  global case when an event carries no object ids) so multi-case interleaving is
  handled the same way both online and offline miners in this app treat OCEL
  case correlation.
  """

  alias Ex4pm.Event

  @type edge :: {String.t(), String.t()}

  @type t :: %__MODULE__{
          case_id_fun: (Event.t() -> term()),
          last_activity: %{optional(term()) => String.t()},
          edges: %{optional(edge()) => non_neg_integer()},
          activities: %{optional(String.t()) => non_neg_integer()},
          starts: %{optional(String.t()) => non_neg_integer()},
          ends: %{optional(String.t()) => non_neg_integer()},
          event_count: non_neg_integer(),
          max_cases: pos_integer(),
          max_edges: pos_integer(),
          evicted: non_neg_integer(),
          dropped_edges: non_neg_integer(),
          evicted_ends: %{optional(String.t()) => non_neg_integer()},
          seq: non_neg_integer(),
          case_seq: %{optional(term()) => non_neg_integer()},
          order: :gb_trees.tree()
        }

  defstruct case_id_fun: nil,
            last_activity: %{},
            edges: %{},
            activities: %{},
            starts: %{},
            ends: %{},
            event_count: 0,
            max_cases: 100_000,
            max_edges: 100_000,
            evicted: 0,
            dropped_edges: 0,
            evicted_ends: %{},
            seq: 0,
            case_seq: %{},
            order: :gb_trees.empty()

  @doc """
  New empty incremental DFG state. `opts[:case_id_fun]` overrides case correlation;
  `opts[:max_cases]` / `opts[:max_edges]` override the caps (defaults from app env
  `:incremental_max_cases` / `:incremental_max_edges`, 100_000 each). Cases beyond the cap
  are evicted least-recently-updated first and counted in `evicted`.
  """
  @spec new(keyword()) :: t()
  def new(opts \\ []) do
    case_id_fun = Keyword.get(opts, :case_id_fun, &default_case_id/1)

    %__MODULE__{
      case_id_fun: case_id_fun,
      max_cases: Keyword.get(opts, :max_cases) || default_max_cases(),
      max_edges: Keyword.get(opts, :max_edges) || default_max_edges()
    }
  end

  @doc """
  Fold exactly one new event into the running DFG state.

  Real incremental update: touches only the edges/activity counters implicated
  by this single event and the case's previous activity — never rescans prior
  events.
  """
  @spec update(t(), Event.t()) :: t()
  def update(%__MODULE__{} = state, %Event{} = event) do
    case_id = state.case_id_fun.(event)
    activity = event.activity

    activities =
      case Map.fetch(state.activities, activity) do
        :error -> Map.put(state.activities, activity, 1)
        {:ok, v} -> Map.put(state.activities, activity, v + 1)
      end

    event_count = state.event_count + 1

    new_state =
      case Map.fetch(state.last_activity, case_id) do
        {:ok, prev_activity} ->
          edge = {prev_activity, activity}

          %{
            bump_edge(state, edge)
            | activities: activities,
              event_count: event_count,
              last_activity: Map.put(state.last_activity, case_id, activity)
          }

        :error ->
          starts =
            case Map.fetch(state.starts, activity) do
              :error -> Map.put(state.starts, activity, 1)
              {:ok, v} -> Map.put(state.starts, activity, v + 1)
            end

          %{
            state
            | activities: activities,
              starts: starts,
              event_count: event_count,
              last_activity: Map.put(state.last_activity, case_id, activity)
          }
      end

    new_state |> touch(case_id) |> evict_cases()
  end

  # Edge count is bounded by `max_edges`; once full, unseen edges are dropped (counted).
  defp bump_edge(state, edge) do
    case Map.fetch(state.edges, edge) do
      {:ok, v} ->
        %{state | edges: Map.put(state.edges, edge, v + 1)}

      :error ->
        if map_size(state.edges) < state.max_edges do
          %{state | edges: Map.put(state.edges, edge, 1)}
        else
          %{state | dropped_edges: state.dropped_edges + 1}
        end
    end
  end

  # LRU bookkeeping: case_id => seq and seq => case_id (ordered, oldest first).
  defp touch(state, case_id) do
    seq = state.seq + 1

    order =
      case Map.fetch(state.case_seq, case_id) do
        {:ok, old} -> :gb_trees.delete(old, state.order)
        :error -> state.order
      end

    %{
      state
      | seq: seq,
        case_seq: Map.put(state.case_seq, case_id, seq),
        order: :gb_trees.insert(seq, case_id, order)
    }
  end

  # Evicts least-recently-updated cases; their last activity is folded into `evicted_ends`.
  defp evict_cases(%{max_cases: max, last_activity: la} = state) when map_size(la) <= max,
    do: state

  defp evict_cases(state) do
    {_seq, case_id, order} = :gb_trees.take_smallest(state.order)
    {last, la} = Map.pop(state.last_activity, case_id)

    evict_cases(%{
      state
      | order: order,
        last_activity: la,
        case_seq: Map.delete(state.case_seq, case_id),
        evicted_ends: Map.update(state.evicted_ends, last, 1, &(&1 + 1)),
        evicted: state.evicted + 1
    })
  end

  @doc "Default case cap (app env `:incremental_max_cases`, default 100_000)."
  @spec default_max_cases() :: pos_integer()
  def default_max_cases, do: env_cap(:incremental_max_cases, 100_000)

  @doc "Default edge cap (app env `:incremental_max_edges`, default 100_000)."
  @spec default_max_edges() :: pos_integer()
  def default_max_edges, do: env_cap(:incremental_max_edges, 100_000)

  defp env_cap(key, default) do
    case Application.get_env(:ex4pm, key, default) do
      n when is_integer(n) and n > 0 -> n
      _ -> default
    end
  end

  @doc """
  Finalize a state that has consumed a bounded stream by recording per-case
  end activities (the trailing activity of each case seen so far). Idempotent
  and non-destructive w.r.t. `edges`/`activities` — only touches `ends`.
  """
  @spec finalize(t()) :: t()
  def finalize(%__MODULE__{} = state) do
    ends =
      Enum.reduce(state.last_activity, state.evicted_ends, fn {_case_id, activity}, acc ->
        case Map.fetch(acc, activity) do
          :error -> Map.put(acc, activity, 1)
          {:ok, v} -> Map.put(acc, activity, v + 1)
        end
      end)

    %{state | ends: ends}
  end

  @doc """
  Batch-computed DFG over a full event list, used only as a cross-check oracle.
  Implemented as a fold through the *same* `update/2` step used for streaming,
  so equivalence with the incremental path is structural, not coincidental.
  """
  @spec from_events([Event.t()], keyword()) :: t()
  def from_events(events, opts \\ []) when is_list(events) do
    opts
    |> new()
    |> then(fn state -> Enum.reduce(events, state, &update(&2, &1)) end)
    |> finalize()
  end

  @doc "Directly-follows edge frequency map, `{from, to} => count`."
  @spec dfg(t()) :: %{optional(edge()) => non_neg_integer()}
  def dfg(%__MODULE__{edges: edges}), do: edges

  defp default_case_id(%Event{object_ids: [first | _]}), do: first
  defp default_case_id(%Event{}), do: :__global__
end
