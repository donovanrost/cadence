defmodule Cadence.History.ScalingRecipe do
  @moduledoc """
  What each row of a scaling world looks like, as pure functions from an index to attributes
  (no Repo, no processes). Both sizes of a world use the same functions, so the set of distinct
  values is the same at both and only the count differs (P1 section 5).

  The inserts live in `CadenceWeb.ScalingWorlds` (P3). The aged mission (H1) builds its history from
  the same package; `Cadence.History.World` is the larger recipe, this one is the cheap per-row one.
  """

  @doc "Attributes of the `i`th spacecraft (1-based)."
  @spec spacecraft(pos_integer()) :: keyword()
  def spacecraft(i), do: [display_name: "SC-#{i}"]

  @doc """
  Attributes of the `i`th command request of the mission's history: a request released and
  verified, one every minute going back from `now`, spread over `endpoints`.
  """
  @spec command_request(pos_integer(), DateTime.t(), [String.t()]) :: map()
  def command_request(i, now, endpoints) do
    %{
      source_endpoint_ref: Enum.at(endpoints, rem(i, length(endpoints))),
      mission_model_revision_id: "model_history",
      command_id: "command_history",
      command_name: "Set_power",
      command_display_name: "Set power",
      lifecycle_state: :released,
      requested_by: %{"actor_kind" => "user", "user_id" => "history-operator"},
      argument_values: %{"amount" => rem(i, 5)},
      resolved_argument_values: %{"amount" => rem(i, 5), "channel" => "primary"},
      critical: false,
      significance: :routine,
      requested_at: DateTime.add(now, -60 * i, :second)
    }
  end
end
