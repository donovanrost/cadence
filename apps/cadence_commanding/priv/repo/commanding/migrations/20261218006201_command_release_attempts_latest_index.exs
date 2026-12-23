defmodule Cadence.Repo.Migrations.CommandReleaseAttemptsLatestIndex do
  @moduledoc """
  R62: the latest release attempt of a request, in the projection's order (`attempted_at`, then
  id), as one index probe. The open-command counts read each open request's latest attempt; the
  attempts behind it (a retried release keeps its earlier ones) are not read.
  """
  use Ecto.Migration

  def change do
    create(
      index(
        :command_release_attempts,
        [
          :organization_id,
          :mission_id,
          :command_request_id,
          {:desc, :attempted_at},
          {:desc, :command_release_attempt_id}
        ],
        prefix: "commanding",
        name: :command_release_attempts_latest_idx
      )
    )
  end
end
