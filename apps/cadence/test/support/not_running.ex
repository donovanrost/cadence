defmodule Cadence.TestSupport.NotRunning do
  @moduledoc """
  Asserts that processes registered under a module's name are not running. A test of a lower layer
  proves "the layers above did not start" by naming their supervisors as strings: the name of a
  module the test's own app does not contain must not be a compile-time reference.
  """

  import ExUnit.Assertions

  @spec assert_not_running([String.t() | module()]) :: :ok
  def assert_not_running(names) when is_list(names) do
    for name <- names do
      module = if is_binary(name), do: Module.concat([name]), else: name
      assert Process.whereis(module) == nil, "#{inspect(module)} started, it must not have"
    end

    :ok
  end
end
