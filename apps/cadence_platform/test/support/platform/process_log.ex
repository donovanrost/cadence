defmodule Cadence.Platform.ProcessLog do
  @moduledoc """
  The log lines written by named processes only.

  `ExUnit.CaptureLog.capture_log/1` takes every line of the VM, so an async test that asserts on a
  log (or on its absence) also sees the warnings of the other test modules running beside it
  (BUG-ORCH-11). This captures with a Logger handler that keeps only events whose `pid` metadata is
  one of the given processes.
  """

  @doc """
  Runs `fun`, and returns the messages logged by `pids` (a list, or a function returning one,
  called after `fun` so a process started inside it is included).
  """
  @spec capture([pid()] | (-> [pid()]), (-> any())) :: String.t()
  def capture(pids, fun) do
    id = :"process_log_#{System.unique_integer([:positive])}"
    me = self()
    owned = fn -> if is_function(pids, 0), do: pids.(), else: pids end

    :ok =
      :logger.add_handler(id, __MODULE__, %{
        config: %{owner: me, pids: owned},
        level: :all
      })

    try do
      fun.()
    after
      :logger.remove_handler(id)
    end

    collect([])
  end

  defp collect(acc) do
    receive do
      {:process_log, line} -> collect([line | acc])
    after
      0 -> acc |> Enum.reverse() |> Enum.join("\n")
    end
  end

  @doc false
  def log(%{meta: meta, msg: msg}, %{config: %{owner: owner, pids: pids}}) do
    if Map.get(meta, :pid) in pids.() do
      send(owner, {:process_log, message(msg)})
    end

    :ok
  end

  defp message({:string, string}), do: IO.chardata_to_string(string)

  defp message({:report, report}), do: inspect(report)

  defp message({format, args}) when is_list(args),
    do: format |> :io_lib.format(args) |> IO.chardata_to_string()
end
