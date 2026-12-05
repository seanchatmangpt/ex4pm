defmodule Ex4pmEngine.InputCapsTest do
  @moduledoc "Real temp files, real ETS, real wasm drift statistics; no mocks."
  use ExUnit.Case, async: false

  doctest Ex4pmEngine.InputCaps

  alias Ex4pm.Stream.DriftSink
  alias Ex4pmEngine.{InputCaps, StochasticProfiler, StreamingEngine}

  setup do
    dir = Path.join(System.tmp_dir!(), "ex4pm_caps_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, dir: dir}
  end

  defp write_log(dir, name, lines) do
    path = Path.join(dir, name)
    File.write!(path, Enum.join(lines, "\n") <> "\n")
    path
  end

  defp event(act, obj),
    do: ~s({"ocel:activity":"#{act}","ocel:omap":["#{obj}"],"ocel:vmap":{"duration_ms":5}})

  test "resolve/1 honours defaults, overrides win" do
    assert %{max_bytes: 268_435_456, max_lines: 5_000_000, max_distinct_keys: 100_000} =
             InputCaps.resolve()

    assert %{max_bytes: 10} = InputCaps.resolve(max_bytes: 10)
  end

  test "normal file works on both engines", %{dir: dir} do
    path = write_log(dir, "ok.ndjson", [event("a", "o1"), event("b", "o1"), event("a", "o2")])

    stats = StreamingEngine.process_file(path)
    assert stats.total_events == 3
    assert stats.unique_activities == 2
    assert stats.unique_objects == 2

    profile = StochasticProfiler.profile(path)
    assert profile.total_events == 3
  end

  test "oversize file is rejected before streaming", %{dir: dir} do
    path = write_log(dir, "big.ndjson", [event("a", "o1"), event("b", "o2")])

    assert {:error, {:input_too_large, %{kind: :bytes, max: 10}}} =
             StreamingEngine.process_file(path, input_caps: [max_bytes: 10])

    assert {:error, {:input_too_large, %{kind: :bytes}}} =
             StochasticProfiler.profile(path, input_caps: [max_bytes: 10])
  end

  test "line cap is enforced", %{dir: dir} do
    path = write_log(dir, "lines.ndjson", for(i <- 1..10, do: event("a", "o#{i}")))

    assert {:error, {:input_too_large, %{kind: :lines, max: 5}}} =
             StreamingEngine.process_file(path, input_caps: [max_lines: 5])

    assert {:error, {:input_too_large, %{kind: :lines}}} =
             StochasticProfiler.profile(path, input_caps: [max_lines: 5])
  end

  test "distinct-key cap is enforced and tables are cleaned up", %{dir: dir} do
    path = write_log(dir, "keys.ndjson", for(i <- 1..50, do: event("a", "o#{i}")))
    before = length(:ets.all())

    assert {:error, {:too_many_keys, :objects}} =
             StreamingEngine.process_file(path, input_caps: [max_distinct_keys: 5])

    assert {:error, {:too_many_keys, :objects}} =
             StochasticProfiler.profile(path, input_caps: [max_distinct_keys: 5])

    assert length(:ets.all()) == before
  end

  test "missing file is a typed error" do
    assert {:error, {:file_unreadable, :enoent}} =
             StreamingEngine.process_file("/nonexistent/ex4pm/x.ndjson")
  end

  test "drift sink retains only the newest max_reports reports" do
    {:ok, pid} = DriftSink.start_link(window: 5, max_reports: 3)
    values = for i <- 0..59, do: 10.0 + rem(i * 7, 5) * 0.1

    for {v, i} <- Enum.with_index(values), do: DriftSink.observe(pid, {v, i, "s1"})

    # 12 windows: 1 reference + 11 tested; only 3 retained.
    assert length(DriftSink.reports(pid)) == 3
  end

  test "powl_bridge read_json is typed on malformed and oversize input", %{dir: dir} do
    # powl_bridge.exs is a script; load only its SmaltBridge module source.
    src = File.read!(Path.expand("../../priv/smalt/powl_bridge.exs", __DIR__))

    # The module ends at the first column-0 `end` line after its header; the
    # trailing script (`case System.argv() ...`) has its own column-0 `end`
    # later, so slice by line instead of by regex.
    lines = String.split(src, "\n")
    start = Enum.find_index(lines, &(&1 == "defmodule SmaltBridge do"))
    assert is_integer(start)

    stop =
      lines
      |> Enum.with_index()
      |> Enum.find_value(fn {l, i} -> if i > start and l == "end", do: i end)

    assert is_integer(stop)
    mod_src = lines |> Enum.slice(start..stop) |> Enum.join("\n")

    [{mod, _}] = Code.compile_string("alias Ex4pm.EventLog\n" <> mod_src)

    bad = Path.join(dir, "bad.json")
    File.write!(bad, "{not json")
    good = Path.join(dir, "good.json")
    File.write!(good, ~s({"a":1}))

    assert {:error, {:invalid_json, ^bad}} = mod.read_json(bad)
    assert {:ok, %{"a" => 1}} = mod.read_json(good)
    assert {:error, {:file_unreadable, _, :enoent}} = mod.read_json(dir <> "/nope")

    prior = Application.fetch_env(:ex4pm, :input_caps)

    on_exit(fn ->
      case prior do
        {:ok, v} -> Application.put_env(:ex4pm, :input_caps, v)
        :error -> Application.delete_env(:ex4pm, :input_caps)
      end
    end)

    Application.put_env(:ex4pm, :input_caps, max_bytes: 3)
    assert {:error, {:input_too_large, ^good, 3}} = mod.read_json(good)
  end
end
