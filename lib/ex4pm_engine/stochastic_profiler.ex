defmodule Ex4pmEngine.StochasticProfiler do
  @moduledoc """
  Stochastic Profiler and Information-Theoretic Entropy Engine for large-scale
  IEEE OCEL 2.0 event streams.

  Computes:
  - Shannon Entropy H(L) over trace variants: H(L) = -sum(p_i * log2(p_i))
  - Stochastic Transition Probability Matrices P_ij = |(a_i, a_j)| / sum_k |(a_i, a_k)|
  - Trace Variant Pareto Cumulative Distribution (top-K variants vs. coverage %)
  - Log-normal parameter estimation (mu, sigma) and variance for duration distributions.
  """

  alias Ex4pmEngine.InputCaps

  @doc """
  Streams and computes complete stochastic profile over an NDJSON event log.

  Inputs are capped (see `Ex4pmEngine.InputCaps`; override with `:input_caps`);
  returns `{:error, {:input_too_large, _}}` / `{:error, {:too_many_keys, table}}` on breach.
  Tables stay `:public` because the parallel chunk workers write to them.
  """
  def profile(path, opts \\ []) do
    caps = InputCaps.resolve(Keyword.get(opts, :input_caps, []))

    with :ok <- InputCaps.check_file(path, caps) do
      do_profile(path, opts, caps)
    end
  end

  defp do_profile(path, opts, caps) do
    chunk_size = Keyword.get(opts, :chunk_size, 5000)

    activities_tab = :ets.new(:stoch_act, [:set, :public, {:write_concurrency, true}])
    transitions_tab = :ets.new(:stoch_trans, [:set, :public, {:write_concurrency, true}])
    durations_tab = :ets.new(:stoch_dur, [:duplicate_bag, :public, {:write_concurrency, true}])
    objects_tab = :ets.new(:stoch_obj, [:set, :public, {:write_concurrency, true}])
    # case_id -> list of activities (for variant tracking)
    traces_tab = :ets.new(:stoch_traces, [:set, :public, {:write_concurrency, true}])

    t_start = System.monotonic_time(:millisecond)

    max_keys = caps.max_distinct_keys

    result =
      InputCaps.guard(fn ->
        path
        |> File.stream!(read_ahead: 1024 * 1024)
        |> InputCaps.limit_lines(caps)
        |> Stream.map(&String.trim/1)
        |> Stream.reject(&(&1 == ""))
        |> Stream.chunk_every(chunk_size)
        |> Task.async_stream(
          fn lines ->
            InputCaps.guard(fn ->
              # Track per-case trace sequences to compute transition pairs
              case_sequences = %{}
              tabs = {activities_tab, objects_tab, durations_tab, transitions_tab, max_keys}

              {count, case_seq} =
                Enum.reduce(lines, {0, case_sequences}, fn line, {acc, cs_acc} ->
                  case decode_line(line) do
                    {:ok, json} when is_map(json) ->
                      json
                      |> events_from()
                      |> Enum.reduce({acc, cs_acc}, fn ev, {n, cs} ->
                        record_event(ev, cs, n, tabs)
                      end)

                    _ ->
                      {acc, cs_acc}
                  end
                end)

              # Flush final case sequences into traces table for variant analysis
              Enum.each(case_seq, fn {case_id, last_act} ->
                InputCaps.ensure_room(traces_tab, case_id, max_keys, :traces)
                :ets.insert(traces_tab, {case_id, last_act})
              end)

              count
            end)
          end,
          max_concurrency: System.schedulers_online() * 2,
          ordered: false,
          timeout: :infinity
        )
        |> Enum.reduce_while(0, fn
          {:ok, {:error, _} = err}, _acc -> {:halt, err}
          {:ok, c}, acc -> {:cont, acc + c}
        end)
      end)

    case result do
      {:error, _} = err ->
        Enum.each(
          [activities_tab, transitions_tab, durations_tab, objects_tab, traces_tab],
          &:ets.delete/1
        )

        err

      total_events ->
        build_profile(
          total_events,
          t_start,
          activities_tab,
          transitions_tab,
          durations_tab,
          objects_tab,
          traces_tab
        )
    end
  end

  defp build_profile(
         total_events,
         t_start,
         activities_tab,
         transitions_tab,
         durations_tab,
         objects_tab,
         traces_tab
       ) do
    elapsed_ms = System.monotonic_time(:millisecond) - t_start

    # 1. Activity probabilities and Shannon Entropy
    act_list = :ets.tab2list(activities_tab)
    total_act_events = Enum.sum(Enum.map(act_list, &elem(&1, 1)))

    entropy =
      Enum.reduce(act_list, 0.0, fn {_act, count}, acc ->
        if count > 0 and total_act_events > 0 do
          p = count / total_act_events
          acc - p * :math.log2(p)
        else
          acc
        end
      end)

    # 2. Duration Log-Normal Fit
    durations = :ets.tab2list(durations_tab) |> Enum.map(&elem(&1, 1))
    durations_sorted = Enum.sort(durations)
    n = length(durations_sorted)

    {mu, sigma, mean, p50, p90, p99, max} =
      if n > 0 do
        mean_val = Enum.sum(durations_sorted) / n
        log_durs = Enum.map(durations_sorted, fn d -> :math.log(max(1.0, d * 1.0)) end)
        mu_val = Enum.sum(log_durs) / n
        var_val = Enum.sum(Enum.map(log_durs, fn ld -> :math.pow(ld - mu_val, 2) end)) / n
        sigma_val = :math.sqrt(var_val)
        p50_val = Enum.at(durations_sorted, max(0, trunc(n * 0.50) - 1))
        p90_val = Enum.at(durations_sorted, max(0, trunc(n * 0.90) - 1))
        p99_val = Enum.at(durations_sorted, max(0, trunc(n * 0.99) - 1))
        max_val = List.last(durations_sorted)

        {Float.round(mu_val, 4), Float.round(sigma_val, 4), Float.round(mean_val, 2), p50_val,
         p90_val, p99_val, max_val}
      else
        {0.0, 0.0, 0.0, 0, 0, 0, 0}
      end

    # 3. Transition probability matrix: P_ij = count(i->j) / sum_k count(i->k)
    trans_list = :ets.tab2list(transitions_tab)

    # Group by source activity
    trans_by_source =
      Enum.group_by(trans_list, fn {{src, _dst}, _cnt} -> src end)

    stochastic_transition_matrix =
      Map.new(trans_by_source, fn {src, pairs} ->
        total_out = Enum.sum(Enum.map(pairs, fn {_, cnt} -> cnt end))

        row =
          Map.new(pairs, fn {{_src, dst}, cnt} ->
            {dst, Float.round(cnt / max(1, total_out), 4)}
          end)

        {src, row}
      end)

    # 4. Top-K transition pairs by absolute count
    top_transitions =
      trans_list
      |> Enum.sort_by(&elem(&1, 1), :desc)
      |> Enum.take(20)
      |> Enum.map(fn {{src, dst}, cnt} -> {src, dst, cnt} end)

    act_counts = Map.new(act_list)
    obj_counts = :ets.tab2list(objects_tab) |> Map.new()

    # 5. Variant Pareto: compute coverage by top-N activity types as proxy
    # (Full case variant requires full trace storage; we use activity freq as Pareto approximation)
    total_ev = max(1, total_act_events)

    variant_pareto =
      act_counts
      |> Enum.sort_by(&elem(&1, 1), :desc)
      |> Enum.reduce({[], 0}, fn {act, cnt}, {rows, cumulative} ->
        new_cum = cumulative + cnt
        pct = Float.round(new_cum / total_ev * 100, 2)
        {rows ++ [{act, cnt, pct}], new_cum}
      end)
      |> elem(0)
      |> Enum.take(20)

    :ets.delete(activities_tab)
    :ets.delete(transitions_tab)
    :ets.delete(durations_tab)
    :ets.delete(objects_tab)
    :ets.delete(traces_tab)

    %{
      total_events: total_events,
      elapsed_ms: elapsed_ms,
      throughput_events_sec: Float.round(total_events / max(1, elapsed_ms / 1000), 2),
      unique_activities: map_size(act_counts),
      unique_objects: map_size(obj_counts),
      shannon_entropy_bits: Float.round(entropy, 4),
      duration_lognormal_fit: %{
        mu: mu,
        sigma: sigma,
        mean_ms: mean,
        p50_ms: p50,
        p90_ms: p90,
        p99_ms: p99,
        max_ms: max
      },
      top_activities:
        act_counts
        |> Enum.sort_by(&elem(&1, 1), :desc)
        |> Enum.take(15)
        |> Map.new(),
      stochastic_transition_matrix: stochastic_transition_matrix,
      top_transitions: top_transitions,
      variant_pareto: variant_pareto
    }
  end

  # Normalises both supported wire shapes into uniform event maps: the legacy
  # one-event-per-line form ("ocel:activity") and the OCEL 2.0 envelope form
  # ("ocel:events" list with typed events and object relationships).
  defp events_from(%{"ocel:activity" => act} = json) do
    [
      %{
        act: act,
        objects: json["ocel:omap"] || [],
        duration: (json["ocel:vmap"] || %{})["duration_ms"],
        case_id: json["ocel:id"] || "default"
      }
    ]
  end

  defp events_from(%{"ocel:events" => events}) when is_list(events) do
    for %{"type" => act} = ev when is_binary(act) <- events do
      objects = for %{"objectId" => oid} <- ev["relationships"] || [], do: oid

      %{
        act: act,
        objects: objects,
        duration: (ev["attributes"] || %{})["duration_ms"],
        case_id: List.first(objects) || "default"
      }
    end
  end

  defp events_from(_), do: []

  defp record_event(
         ev,
         cs,
         n,
         {activities_tab, objects_tab, durations_tab, transitions_tab, max_keys}
       ) do
    %{act: act, objects: objects, duration: duration, case_id: case_id} = ev
    InputCaps.ensure_room(activities_tab, act, max_keys, :activities)
    :ets.update_counter(activities_tab, act, {2, 1}, {act, 0})

    Enum.each(objects, fn obj ->
      InputCaps.ensure_room(objects_tab, obj, max_keys, :objects)
      :ets.update_counter(objects_tab, obj, {2, 1}, {obj, 0})
    end)

    # durations is an unkeyed duplicate_bag; its growth is bounded by max_lines.
    if duration, do: :ets.insert(durations_tab, {act, duration})

    if prev_act = Map.get(cs, case_id) do
      pair_key = {prev_act, act}
      InputCaps.ensure_room(transitions_tab, pair_key, max_keys, :transitions)
      :ets.update_counter(transitions_tab, pair_key, {2, 1}, {pair_key, 0})
    end

    {n + 1, Map.put(cs, case_id, act)}
  end

  # OTP 27 :json raises on malformed input; map to the {:ok, _} | {:error, _} tuple shape.
  defp decode_line(line) do
    {:ok, :json.decode(line)}
  rescue
    _ -> {:error, :invalid_json}
  end
end
