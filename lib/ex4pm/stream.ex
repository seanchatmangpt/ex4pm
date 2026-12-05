defmodule Ex4pm.Stream.Producer do
  @moduledoc "Finite Broadway producer for admitted observation enumerables."

  use GenStage
  @behaviour Broadway.Acknowledger

  def start_link(opts), do: GenStage.start_link(__MODULE__, opts)

  @impl true
  def init(opts) do
    events = Keyword.fetch!(opts, :events)
    # Demand-driven pull: hold an Enumerable.reduce continuation, never materialise the source.
    cont = fn acc -> Enumerable.reduce(events, acc, &suspend_each/2) end
    {:producer, %{cont: cont, ack_target: Keyword.get(opts, :ack_target)}}
  end

  @impl true
  def handle_demand(demand, %{cont: cont} = state) when demand > 0 do
    {events, cont} = pull(cont, demand)

    messages =
      Enum.map(events, fn event ->
        %Broadway.Message{
          data: event,
          acknowledger: {__MODULE__, state.ack_target || make_ref(), nil}
        }
      end)

    {:noreply, messages, %{state | cont: cont}}
  end

  defp suspend_each(item, acc), do: {:suspend, [item | acc]}

  # Pulls at most `n` items; returns {items_in_order, next_continuation}.
  defp pull(cont, n), do: pull(cont, n, [])

  defp pull(cont, 0, acc), do: {Enum.reverse(acc), cont}

  defp pull(cont, n, acc) when is_function(cont, 1) do
    case cont.({:cont, []}) do
      {:suspended, [item], next} ->
        pull(next, n - 1, [item | acc])

      {:done, _} ->
        {Enum.reverse(acc), &exhausted/1}

      {:halted, _} ->
        {Enum.reverse(acc), &exhausted/1}
    end
  end

  defp exhausted(_), do: {:done, []}

  @impl Broadway.Acknowledger
  def ack(target, successful, failed) when is_pid(target) do
    send(target, {:ex4pm_stream_ack, successful, failed})
    :ok
  end

  def ack(_ack_ref, _successful, _failed), do: :ok
end

defmodule Ex4pm.Stream.Pipeline do
  @moduledoc "Broadway process-observation pipeline. Sinks receive observations, never ambient DO authority."

  use Broadway

  alias Broadway.Message
  alias Ex4pm.{Event, OCEL}

  def start_link(opts) do
    name = Keyword.get(opts, :name, __MODULE__)
    sink = Keyword.fetch!(opts, :sink)
    events = Keyword.fetch!(opts, :events)
    objects = Keyword.get(opts, :objects, %{})

    Broadway.start_link(__MODULE__,
      name: name,
      context: %{sink: sink, objects: objects},
      producer: [
        module:
          {Ex4pm.Stream.Producer, [events: events, ack_target: Keyword.get(opts, :ack_target)]},
        concurrency: Keyword.get(opts, :producer_concurrency, 1)
      ],
      processors: [
        default: [
          concurrency: Keyword.get(opts, :processor_concurrency, System.schedulers_online()),
          max_demand: Keyword.get(opts, :max_demand, 10),
          min_demand: Keyword.get(opts, :min_demand, 5)
        ]
      ]
    )
  end

  @impl true
  def handle_message(_processor, %Message{data: %Event{} = event} = message, %{sink: sink}) do
    sink.(event)
    message
  end

  def handle_message(_processor, %Message{data: raw} = message, %{sink: sink, objects: objects}) do
    case OCEL.normalize(%{events: [raw], objects: objects}) do
      {:ok, %{events: [event]}} ->
        sink.(event)
        Message.update_data(message, fn _ -> event end)

      {:error, refusal} ->
        Message.failed(message, refusal)
    end
  end
end
