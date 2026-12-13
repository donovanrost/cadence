defmodule Cadence.Platform.Repo do
  @moduledoc """
  The one Ecto repo. Its telemetry prefix stays `[:cadence, :repo]` (set in `config/config.exs`;
  Ecto would derive it from the module name): repo tracing and the metric catalog attach to those
  event names.
  """

  use Ecto.Repo,
    otp_app: :cadence,
    adapter: Ecto.Adapters.Postgres
end
