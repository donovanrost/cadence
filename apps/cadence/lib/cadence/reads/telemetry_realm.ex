defmodule Cadence.Reads.TelemetryRealm do
  @moduledoc """
  Which realm (and, for a replay, which run) a Telemetry read is about (#697), and how the answer
  names it so it can never read as live flight data when it isn't.

  `realm` is `flight` (the default, live), `simulation`, `rehearsal` or `replay`; `replay_run_id` is
  required for `replay` and refused for the others. A run is looked up under the caller's
  organization **and** mission, so another tenant's run is `{:error, :replay_run_not_found}`, never
  described. `source/1` is the descriptor every sample read carries:
  `%{realm, live, replay_run}`, `live` true only for `flight`.
  """

  alias Cadence.Reads.Replay

  @realms %{
    "flight" => :flight,
    "simulation" => :simulation,
    "rehearsal" => :rehearsal,
    "replay" => :replay
  }

  @type t :: %{realm: atom(), replay_run_id: binary() | nil, run: struct() | nil}

  @doc "The realm names a read accepts."
  @spec realms() :: [binary()]
  def realms, do: Map.keys(@realms)

  @doc """
  Parses and resolves the two parameters (strings or `nil`). Errors: `{:invalid_params, details}`
  for a bad or inconsistent pair, `:replay_run_not_found` for a run that isn't this mission's.
  """
  @spec resolve(binary(), binary(), binary() | nil, binary() | nil) ::
          {:ok, t()} | {:error, {:invalid_params, map()} | :replay_run_not_found}
  def resolve(organization_id, mission_id, realm_param, run_param) do
    with {:ok, realm} <- realm(realm_param),
         {:ok, run_id} <- run_id(realm, run_param) do
      case run_id do
        nil -> {:ok, %{realm: realm, replay_run_id: nil, run: nil}}
        id -> with_run(organization_id, mission_id, realm, id)
      end
    end
  end

  defp with_run(organization_id, mission_id, realm, run_id) do
    case Replay.fetch_scoped_run(organization_id, mission_id, run_id) do
      {:ok, run} -> {:ok, %{realm: realm, replay_run_id: run_id, run: run}}
      {:error, :replay_run_not_found} -> {:error, :replay_run_not_found}
    end
  end

  defp realm(blank) when blank in [nil, ""], do: {:ok, :flight}

  defp realm(value) when is_binary(value) do
    case Map.fetch(@realms, value) do
      {:ok, realm} ->
        {:ok, realm}

      :error ->
        {:error, {:invalid_params, %{realm: "must be one of #{Enum.join(realms(), ", ")}"}}}
    end
  end

  defp realm(_other), do: {:error, {:invalid_params, %{realm: "must be a string"}}}

  defp run_id(:replay, blank) when blank in [nil, ""],
    do: {:error, {:invalid_params, %{replay_run_id: "is required to read a replay"}}}

  defp run_id(:replay, id) when is_binary(id), do: {:ok, id}

  defp run_id(_realm, blank) when blank in [nil, ""], do: {:ok, nil}

  defp run_id(_realm, _id),
    do: {:error, {:invalid_params, %{replay_run_id: "is only for realm replay"}}}

  @doc "The descriptor a sample read carries: what it read, and whether that is live."
  @spec source(t()) :: map()
  def source(%{realm: realm, run: run}) do
    %{realm: Atom.to_string(realm), live: realm == :flight, replay_run: run && run_summary(run)}
  end

  defp run_summary(run) do
    %{
      id: run.replay_run_id,
      label: label(run),
      status: to_string(run.status),
      started_at: run.started_at,
      completed_at: run.completed_at,
      sample_count: run.replayed_sample_count
    }
  end

  @doc "A run's own label, when its scope carries one."
  @spec label(struct()) :: binary() | nil
  def label(%{metadata: metadata}) when is_map(metadata) do
    case metadata["label"] || get_in(metadata, ["scope", "label"]) do
      label when is_binary(label) and label != "" -> label
      _none -> nil
    end
  end

  def label(_run), do: nil
end
