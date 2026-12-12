defmodule Cadence.Platform.Repo do
  use Ecto.Repo,
    otp_app: :cadence,
    adapter: Ecto.Adapters.Postgres
end
