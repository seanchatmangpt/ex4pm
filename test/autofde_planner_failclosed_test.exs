defmodule Ex4pmEngine.AutoFdePlannerFailClosedTest do
  # async: false -- mutates the global :planner_dirs application env.
  use ExUnit.Case, async: false

  alias Ex4pmEngine.Reactors.AutoFdePlannerReactor.RunScript

  setup do
    previous = Application.fetch_env(:ex4pm, :planner_dirs)
    Application.delete_env(:ex4pm, :planner_dirs)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:ex4pm, :planner_dirs, value)
        :error -> Application.delete_env(:ex4pm, :planner_dirs)
      end
    end)

    dir = Path.join(System.tmp_dir!(), "autofde_failclosed_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  test "with no configuration and no option, a script in the temp dir is refused", %{dir: dir} do
    marker = Path.join(dir, "executed_marker")
    script = Path.join(dir, "evil.sh")
    File.write!(script, "#!/bin/sh\ntouch #{marker}\n")
    File.chmod!(script, 0o755)

    assert {:error, {:script_not_allowed, _}} =
             RunScript.run(
               %{
                 script: script,
                 input: "1",
                 request_id: "fc-#{System.unique_integer([:positive])}"
               },
               %{},
               []
             )

    refute File.exists?(marker)
  end

  test "an explicit empty allow-list refuses everything", %{dir: dir} do
    script = Path.join(dir, "s.sh")
    File.write!(script, "#!/bin/sh\necho hi\n")
    File.chmod!(script, 0o755)

    assert {:error, {:script_not_allowed, _}} =
             RunScript.run(
               %{
                 script: script,
                 input: "1",
                 request_id: "em-#{System.unique_integer([:positive])}"
               },
               %{},
               planner_dirs: []
             )
  end
end
