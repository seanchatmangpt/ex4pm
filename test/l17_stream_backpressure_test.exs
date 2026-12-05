defmodule L17StreamBackpressureTest do
  use ExUnit.Case, async: true

  defmodule Consumer do
    use GenStage

    def start_link(producer, max), do: GenStage.start_link(__MODULE__, {producer, max})

    def init({producer, max}),
      do: {:consumer, [], subscribe_to: [{producer, max_demand: max, min_demand: 0}]}

    def handle_subscribe(:producer, _opts, _from, state), do: {:automatic, state}

    def handle_events(events, _from, state) do
      {:noreply, [], state ++ events}
    end

    def handle_call(:events, _from, state), do: {:reply, state, [], state}
  end

  # Manual-demand consumer: never asks on its own; forwards each batch's data to `test`.
  defmodule ManualConsumer do
    use GenStage

    def start_link(producer, test), do: GenStage.start_link(__MODULE__, {producer, test})

    def init({producer, test}),
      do: {:consumer, %{test: test, from: nil}, subscribe_to: [{producer, cancel: :transient}]}

    def handle_subscribe(:producer, _opts, from, state),
      do: {:manual, %{state | from: from}}

    def handle_events(events, _from, state) do
      send(state.test, {:batch, Enum.map(events, & &1.data)})
      {:noreply, [], state}
    end

    # GenStage.ask/2 must run in the consumer process (the producer replies to self()).
    def handle_call({:ask, n}, _from, %{from: from} = state) do
      GenStage.ask(from, n)
      {:reply, :ok, [], state}
    end
  end

  # Collects forwarded batches until `n` items arrived; bounded by assert_receive timeout.
  defp collect(n, acc \\ [])
  defp collect(n, acc) when length(acc) >= n, do: acc

  defp collect(n, acc) do
    assert_receive {:batch, items}, 2_000
    collect(n, acc ++ items)
  end

  defp lazy_stream(counter) do
    Stream.map(1..1_000_000, fn i ->
      :counters.add(counter, 1, 1)
      i
    end)
  end

  # Deadline-bounded poll that yields the scheduler between checks.
  defp wait_until(fun, deadline_ms \\ 2_000) do
    deadline = System.monotonic_time(:millisecond) + deadline_ms
    do_wait(fun, deadline)
  end

  defp do_wait(fun, deadline) do
    cond do
      fun.() ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("condition not reached in budget")

      true ->
        :erlang.yield()
        do_wait(fun, deadline)
    end
  end

  test "producer materialises exactly the demanded elements of a large lazy stream" do
    counter = :counters.new(1, [])
    {:ok, producer} = Ex4pm.Stream.Producer.start_link(events: lazy_stream(counter))
    {:ok, consumer} = ManualConsumer.start_link(producer, self())

    # Manual subscription: nothing is demanded until we ask.
    assert :ok = GenStage.call(consumer, {:ask, 5})
    assert collect(5) == [1, 2, 3, 4, 5]
    # Producer walked exactly 5 of the 1_000_000 source elements; consumer asked for no more.
    assert :counters.get(counter, 1) == 5
    refute_received {:batch, _}

    assert :ok = GenStage.call(consumer, {:ask, 5})
    assert collect(5) == [6, 7, 8, 9, 10]
    assert :counters.get(counter, 1) == 10
  end

  test "finite enumerable is delivered completely and in order" do
    {:ok, producer} = Ex4pm.Stream.Producer.start_link(events: 1..25)
    {:ok, consumer} = Consumer.start_link(producer, 4)

    wait_until(fn -> length(GenStage.call(consumer, :events)) == 25 end)

    assert Enum.map(GenStage.call(consumer, :events), & &1.data) == Enum.to_list(1..25)
  end
end
