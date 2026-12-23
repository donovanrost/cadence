defmodule Cadence.Fleet.Spacecraft do
  @moduledoc """
  Mission-owned spacecraft asset, and the top module of the Spacecraft feature.

  Other layers read and write the fleet through the functions below; the store modules behind
  them are internal. Value types and the ports control implements are under `Contracts`.
  """

  alias Cadence.Boundary.Ids
  alias Cadence.Fleet.Spacecraft.ConfigKinds.ScidHolds
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Fleet.Spacecraft.SpacecraftStore.Bulk
  alias Cadence.Fleet.Spacecraft.SpacecraftStore.Directory
  alias Cadence.Fleet.Spacecraft.SpacecraftStore.FleetPage
  alias Cadence.Fleet.Spacecraft.SpacecraftStore.Overrides
  alias Cadence.Fleet.Spacecraft.StagedScids
  alias Cadence.Platform.Listing.Contracts.Page

  @type t :: %__MODULE__{
          spacecraft_id: binary(),
          organization_id: binary() | nil,
          mission_id: binary(),
          display_name: binary(),
          scid: non_neg_integer() | nil,
          spacecraft_type_id: binary() | nil,
          spacecraft_type_version: pos_integer() | nil,
          metadata: map(),
          lifecycle_state: :active | :archived,
          archived_at: DateTime.t() | nil,
          archived_by: map() | nil,
          commanding_enabled: boolean() | nil,
          telemetry_enabled: boolean() | nil
        }

  defstruct [
    :spacecraft_id,
    :organization_id,
    :mission_id,
    :display_name,
    :scid,
    :spacecraft_type_id,
    :spacecraft_type_version,
    :archived_at,
    :archived_by,
    # L22: set by change sets; nil means "as the spacecraft's configuration has it".
    :commanding_enabled,
    :telemetry_enabled,
    metadata: %{},
    lifecycle_state: :active
  ]

  @spec new(map()) :: t()
  def new(attrs) when is_map(attrs) do
    %__MODULE__{
      spacecraft_id:
        Map.get(attrs, :spacecraft_id, Map.get(attrs, "spacecraft_id", Ids.new("spacecraft"))),
      organization_id: Map.get(attrs, :organization_id, Map.get(attrs, "organization_id")),
      mission_id: Map.fetch!(attrs, :mission_id),
      display_name: Map.fetch!(attrs, :display_name),
      scid: Map.get(attrs, :scid, Map.get(attrs, "scid")),
      spacecraft_type_id:
        Map.get(attrs, :spacecraft_type_id, Map.get(attrs, "spacecraft_type_id")),
      spacecraft_type_version:
        Map.get(attrs, :spacecraft_type_version, Map.get(attrs, "spacecraft_type_version")),
      metadata: Map.get(attrs, :metadata, Map.get(attrs, "metadata", %{})),
      lifecycle_state:
        lifecycle(Map.get(attrs, :lifecycle_state, Map.get(attrs, "lifecycle_state"))),
      archived_at: Map.get(attrs, :archived_at, Map.get(attrs, "archived_at")),
      archived_by: Map.get(attrs, :archived_by, Map.get(attrs, "archived_by")),
      commanding_enabled:
        Map.get(attrs, :commanding_enabled, Map.get(attrs, "commanding_enabled")),
      telemetry_enabled: Map.get(attrs, :telemetry_enabled, Map.get(attrs, "telemetry_enabled"))
    }
  end

  defp lifecycle(state) when state in [:archived, "archived"], do: :archived
  defp lifecycle(_state), do: :active

  @doc "Whether the spacecraft has been archived (#49/#50)."
  @spec archived?(t()) :: boolean()
  def archived?(%__MODULE__{lifecycle_state: state}), do: state == :archived

  @doc "One spacecraft of a mission, without the organization (the mission names it)."
  @spec fetch_spacecraft(binary(), binary()) :: {:ok, t()} | {:error, term()}
  def fetch_spacecraft(mission_id, spacecraft_id),
    do: SpacecraftStore.fetch_spacecraft(mission_id, spacecraft_id)

  @doc "One spacecraft."
  @spec fetch_spacecraft(binary(), binary(), binary()) ::
          {:ok, t()} | {:error, term()}
  def fetch_spacecraft(organization_id, mission_id, spacecraft_id),
    do: SpacecraftStore.fetch_spacecraft(organization_id, mission_id, spacecraft_id)

  @doc "Fetches at most one bounded batch of mission spacecraft in one query."
  @spec fetch_spacecrafts(binary(), binary(), [binary()]) ::
          {:ok, %{optional(binary()) => t()}} | {:error, :batch_bounds_exceeded}
  def fetch_spacecrafts(organization_id, mission_id, spacecraft_ids),
    do: SpacecraftStore.fetch_spacecrafts(organization_id, mission_id, spacecraft_ids)

  @doc "Loads any number of explicitly named spacecraft in bounded fleet batches."
  @spec fetch_spacecrafts_in_batches(binary(), binary(), [binary()]) ::
          {:ok, %{optional(binary()) => t()}} | {:error, :batch_bounds_exceeded}
  def fetch_spacecrafts_in_batches(organization_id, mission_id, spacecraft_ids),
    do: SpacecraftStore.fetch_spacecrafts_in_batches(organization_id, mission_id, spacecraft_ids)

  @doc "A mission's spacecraft; archived ones only with `include_archived: true` (#49/#50)."
  @spec list_spacecraft(binary(), binary(), keyword()) :: [t()]
  def list_spacecraft(organization_id, mission_id, opts \\ []),
    do: SpacecraftStore.list_spacecraft(organization_id, mission_id, opts)

  @doc "The scoped active fleet as a query, for mission-wide aggregates that join their own tables."
  @spec active_fleet_query(binary(), binary()) :: Ecto.Query.t()
  def active_fleet_query(organization_id, mission_id),
    do: SpacecraftStore.active_fleet_query(organization_id, mission_id)

  @doc "One page of a mission's spacecraft."
  @spec list_spacecraft_page(binary(), binary(), [SpacecraftStore.list_opt()]) :: Page.t()
  def list_spacecraft_page(organization_id, mission_id, opts \\ []),
    do: SpacecraftStore.list_spacecraft_page(organization_id, mission_id, opts)

  @doc "Display names by spacecraft id."
  def display_names(organization_id, mission_id, spacecraft_ids, opts \\ []),
    do: SpacecraftStore.display_names(organization_id, mission_id, spacecraft_ids, opts)

  @doc "One page of names among `spacecraft_ids`."
  @spec names_page_of(binary(), binary(), [binary()], {binary(), binary()} | nil, pos_integer()) ::
          {[map()], non_neg_integer()}
  def names_page_of(organization_id, mission_id, spacecraft_ids, after_key, limit),
    do:
      SpacecraftStore.names_page_of(organization_id, mission_id, spacecraft_ids, after_key, limit)

  @doc "A few names among `spacecraft_ids`."
  @spec name_sample(binary(), binary(), [binary()], pos_integer()) :: [map()]
  def name_sample(organization_id, mission_id, spacecraft_ids, limit),
    do: SpacecraftStore.name_sample(organization_id, mission_id, spacecraft_ids, limit)

  @doc "`name_sample/4` for several id sets in one statement: a map of key to samples."
  @spec name_samples(binary(), binary(), %{term() => [binary()]}, pos_integer()) :: %{
          term() => [map()]
        }
  def name_samples(organization_id, mission_id, ids_by_key, limit),
    do: SpacecraftStore.name_samples(organization_id, mission_id, ids_by_key, limit)

  @doc "The mission's fleet counts."
  @spec fleet_summary(binary(), binary()) :: %{
          total: non_neg_integer(),
          missing_scid: non_neg_integer(),
          missing_profile: non_neg_integer(),
          profile_version_counts: [
            %{
              spacecraft_type_id: binary(),
              spacecraft_type_version: pos_integer() | nil,
              count: non_neg_integer()
            }
          ]
        }
  def fleet_summary(organization_id, mission_id),
    do: SpacecraftStore.fleet_summary(organization_id, mission_id)

  @doc "The active mission spacecraft identities needed by contact coverage reads."
  def active_identities(organization_id, mission_id),
    do: SpacecraftStore.active_identities(organization_id, mission_id)

  @doc "Counts a mission's active spacecraft in SQL, without loading their records."
  @spec count_mission_spacecraft(binary(), binary()) :: non_neg_integer()
  def count_mission_spacecraft(organization_id, mission_id),
    do: SpacecraftStore.count_mission_spacecraft(organization_id, mission_id)

  @doc "Which of `spacecraft_ids` are not the mission's active spacecraft (the exceptions only)."
  @spec inactive_ids_among(binary(), binary(), [binary()]) :: [binary()]
  def inactive_ids_among(organization_id, mission_id, spacecraft_ids),
    do: SpacecraftStore.inactive_ids_among(organization_id, mission_id, spacecraft_ids)

  @doc """
  The mission's active spacecraft other than `spacecraft_ids`: their count and the ids of the first
  `limit` by SCID.
  """
  @spec active_excluding_page(binary(), binary(), [binary()], pos_integer()) ::
          %{count: non_neg_integer(), ids: [binary()]}
  def active_excluding_page(organization_id, mission_id, spacecraft_ids, limit),
    do: SpacecraftStore.active_excluding_page(organization_id, mission_id, spacecraft_ids, limit)

  @doc """
  One worst-first page of the active fleet, with the counts of the fleet and of the filter, in one
  statement (R73). The caller passes the state facts it holds, as ranks; see `FleetPage`.
  """
  @spec fleet_page(binary(), binary(), FleetPage.facts(), FleetPage.filter(), keyword()) :: map()
  def fleet_page(organization_id, mission_id, facts, filter, opts),
    do: FleetPage.page(organization_id, mission_id, facts, filter, opts)

  @doc "The ids a fleet filter keeps, worst first: `{ids, truncated?}` (R73)."
  @spec fleet_ids(binary(), binary(), FleetPage.facts(), FleetPage.filter(), pos_integer()) ::
          {[binary()], boolean()}
  def fleet_ids(organization_id, mission_id, facts, filter, limit),
    do: FleetPage.ids(organization_id, mission_id, facts, filter, limit)

  @doc "Every active spacecraft with only what the layout draws, in one statement (R73)."
  @spec fleet_layout(binary(), binary()) :: [t()]
  def fleet_layout(organization_id, mission_id),
    do: FleetPage.layout_rows(organization_id, mission_id)

  @doc "The profile a spacecraft is pinned to."
  def fetch_pinned_profile(mission, spacecraft),
    do: SpacecraftStore.fetch_pinned_profile(mission, spacecraft)

  @doc "The spacecraft pinned to one profile."
  @spec list_pinned_to_profile(binary(), binary(), binary(), keyword()) :: [t()]
  def list_pinned_to_profile(organization_id, mission_id, spacecraft_type_id, opts \\ []),
    do:
      SpacecraftStore.list_pinned_to_profile(
        organization_id,
        mission_id,
        spacecraft_type_id,
        opts
      )

  @doc """
  The ids of the active spacecraft pinned to a profile version that has a routing rule over one of
  the ground stations or transports (the craft a change to those can re-route).
  """
  @spec ids_routing_over(binary(), binary(), [binary()], [binary()]) :: [binary()]
  def ids_routing_over(organization_id, mission_id, station_ids, transport_ids),
    do:
      SpacecraftStore.ids_routing_over(
        organization_id,
        mission_id,
        Enum.uniq(station_ids),
        Enum.uniq(transport_ids)
      )

  @doc "The most spacecraft ids `fetch_spacecrafts/3` takes in one call."
  @spec max_batch_size() :: pos_integer()
  def max_batch_size, do: SpacecraftStore.max_batch_size()

  @doc "Lock spacecraft rows for the current transaction."
  @spec lock_spacecraft(binary(), binary(), [binary()]) ::
          {:ok, %{binary() => t()}} | {:error, :spacecraft_not_found}
  def lock_spacecraft(organization_id, mission_id, spacecraft_ids),
    do: SpacecraftStore.lock_spacecraft(organization_id, mission_id, spacecraft_ids)

  @doc "Pin spacecraft to profile versions."
  @spec put_pins(binary(), binary(), [map()]) :: :ok
  def put_pins(organization_id, mission_id, updates),
    do: SpacecraftStore.put_pins(organization_id, mission_id, updates)

  @doc "The per-spacecraft configuration overrides."
  @spec list_overrides(String.t(), String.t(), [String.t()]) :: %{
          String.t() => %{String.t() => Overrides.override()}
        }
  def list_overrides(organization_id, mission_id, spacecraft_ids),
    do: Overrides.list(organization_id, mission_id, spacecraft_ids)

  @doc "The overrides of the active spacecraft pinned to a profile (or of one of them), with the spacecraft's name."
  @spec list_profile_overrides(String.t(), String.t(), String.t(), String.t() | nil) :: [map()]
  def list_profile_overrides(
        organization_id,
        mission_id,
        spacecraft_type_id,
        spacecraft_id \\ nil
      ),
      do:
        Overrides.list_for_profile(organization_id, mission_id, spacecraft_type_id, spacecraft_id)

  @doc "One page of a profile's overrides (name, id, path order), `limit` rows after `after`."
  @spec page_profile_overrides(String.t(), String.t(), String.t(), keyword()) :: [map()]
  def page_profile_overrides(organization_id, mission_id, spacecraft_type_id, opts),
    do: Overrides.page_for_profile(organization_id, mission_id, spacecraft_type_id, opts)

  @doc "How many overrides a profile's active spacecraft (or one of them) hold, by path."
  @spec profile_override_counts(String.t(), String.t(), String.t(), String.t() | nil) :: %{
          String.t() => pos_integer()
        }
  def profile_override_counts(
        organization_id,
        mission_id,
        spacecraft_type_id,
        spacecraft_id \\ nil
      ),
      do:
        Overrides.counts_by_path_for_profile(
          organization_id,
          mission_id,
          spacecraft_type_id,
          spacecraft_id
        )

  @doc "How many overrides the active spacecraft pinned to each profile hold (`profile id => count`)."
  @spec override_counts_by_profile(String.t(), String.t()) :: %{String.t() => pos_integer()}
  def override_counts_by_profile(organization_id, mission_id),
    do: Overrides.counts_by_profile(organization_id, mission_id)

  @doc "The text values overrides set at `path`."
  @spec override_text_values_at(String.t(), String.t(), String.t()) :: [String.t()]
  def override_text_values_at(organization_id, mission_id, path),
    do: Overrides.text_values_at(organization_id, mission_id, path)

  @doc "The spacecraft directory's counts."
  @spec directory_counts(binary(), binary()) :: %{atom() => non_neg_integer()}
  def directory_counts(organization_id, mission_id),
    do: Directory.counts(organization_id, mission_id)

  @doc "The spacecraft before and after one in its plane (or the fleet), in one statement."
  @spec neighbours(binary(), binary(), binary()) ::
          {:ok, %{prev: map() | nil, next: map() | nil}} | {:error, :spacecraft_not_found}
  def neighbours(organization_id, mission_id, spacecraft_id),
    do: Directory.neighbours(organization_id, mission_id, spacecraft_id)

  @doc "One page of the spacecraft directory."
  @spec directory_page(binary(), binary(), {binary(), binary()} | nil, pos_integer(), map()) ::
          [t()]
  def directory_page(organization_id, mission_id, after_key, limit, filter),
    do: Directory.page(organization_id, mission_id, after_key, limit, filter)

  @doc "The other missions that fly each SCID."
  @spec missions_flying_scids(binary(), [non_neg_integer()], binary()) :: %{
          non_neg_integer() => [binary()]
        }
  def missions_flying_scids(organization_id, scids, except_mission_id),
    do: Bulk.missions_flying_scids(organization_id, scids, except_mission_id)

  @doc "Every SCID in use in the mission: live, archived and staged; sorted, deduplicated."
  @spec staged_scids_in_use(String.t(), String.t(), [map()]) :: [non_neg_integer()]
  def staged_scids_in_use(organization_id, mission_id, staged_ops),
    do: StagedScids.in_use(organization_id, mission_id, staged_ops)

  @doc "The lowest of 1..1023 not in `in_use`; nil when none is free."
  @spec next_free_scid([non_neg_integer()]) :: pos_integer() | nil
  def next_free_scid(in_use), do: StagedScids.next_free(in_use)

  @doc "One same-SCID hold item."
  @spec scid_hold_item(binary(), non_neg_integer(), [map()], map() | nil, pos_integer()) :: map()
  def scid_hold_item(entity_id, scid, accounts, mission, count),
    do: ScidHolds.item(entity_id, scid, accounts, mission, count)

  @doc "The same-SCID hold's reason."
  @spec scid_hold_reason() :: atom()
  def scid_hold_reason, do: ScidHolds.reason()
end
