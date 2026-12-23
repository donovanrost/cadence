defmodule Cadence.GroundNetwork.GroundStations.ConfigKinds.GroundStation do
  @moduledoc """
  Change-set kind for mission ground stations.

  Document: `%{"display_name", "code", "provider", "region", "metadata", "latitude_deg",
  "longitude_deg", "height_m", "elevation_mask_deg"}`. Delete archives the station. Ground
  stations are setup context only (not yet linked to routing), so applying a change has no
  runtime effect.

  The location (#890) is the mission's own, WGS84 geodetic: latitude and longitude come together
  or not at all, and height defaults to 0 m when they are given. The elevation mask defaults to
  5°. A provider's reported location is kept apart (`Cadence.GroundNetwork.GroundStations.StationLocations`) and is
  never part of this document.
  """

  @behaviour Cadence.Platform.ConfigKind

  import Ecto.Query

  alias Cadence.Fleet.ActivationParticipants
  alias Cadence.GroundNetwork.GroundStations.ConfigKinds.GroundStationSchema
  alias Cadence.GroundNetwork.GroundStations.Contracts.GroundStation

  alias Cadence.GroundNetwork.GroundStations.{
    GroundStationBatch,
    GroundStationRow,
    GroundStationStore,
    StationGeometry
  }

  alias Cadence.Platform.ConfigFields, as: F
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Repo

  @fields ~w(display_name code provider region metadata latitude_deg longitude_deg height_m
             elevation_mask_deg)
  @default_mask_deg 5.0

  @impl true
  def kind, do: "ground_station"

  @impl true
  def schema(organization_id, mission_id),
    do: GroundStationSchema.fields(organization_id, mission_id)

  @impl true
  def id_prefix, do: "ground_station"

  @impl true
  def load(organization_id, mission_id, ids) do
    GroundStationRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.ground_station_id in ^ids and row.lifecycle_state == "active"
    )
    |> Repo.all()
    |> Map.new(fn row ->
      station = GroundStationRow.to_domain(row)
      {station.ground_station_id, document(station)}
    end)
  end

  @impl true
  def normalize(:delete, _id, nil), do: {:ok, nil}

  def normalize(_action, _id, %{} = document) do
    document =
      document
      |> Map.put_new("metadata", %{})
      |> blank_code()
      |> geometry_defaults()

    errors =
      F.only(document, @fields) ++
        F.text(document, "display_name", 1..200, required: true, label: "Name") ++
        code_errors(document) ++
        F.text(document, "provider", 1..200, label: "Provider") ++
        F.text(document, "region", 1..200, label: "Region") ++
        F.map(document, "metadata") ++
        geometry_errors(document)

    F.result(document |> floats(), errors)
  end

  def normalize(_action, _id, _document), do: {:error, [F.error("", "Enter the station details")]}

  @impl true
  # Archiving: refused while anything still uses it (director 11-16, ux U82), at stage
  # (stage_check/4) and again here, which re-runs at preview and apply. The uses come from the
  # activation participants, so this kind needs no edge to contacts.
  def validate(organization_id, mission_id, :delete, entity_id, previous, nil) do
    case in_use_errors(entity_id, previous, uses(organization_id, mission_id, entity_id)) do
      nil -> :ok
      errors -> {:error, errors}
    end
  end

  def validate(organization_id, mission_id, action, entity_id, previous, proposed) do
    with :ok <- code_kept(action, previous, proposed) do
      previous_station = previous && new_station(organization_id, mission_id, entity_id, previous)

      organization_id
      |> new_station(mission_id, entity_id, proposed)
      |> GroundStationStore.validate_references(previous_station)
    end
  end

  defp in_use_errors(_entity_id, _previous, nil), do: nil

  defp in_use_errors(entity_id, previous, uses) do
    entity = %{kind: "ground_station", id: entity_id, name: (previous || %{})["display_name"]}

    [
      ""
      |> F.error("This station is still in use, so it can't be archived.")
      |> Map.put(:in_use, %{entity: entity, uses: uses})
    ]
  end

  # ux U25: Code is optional while none is stored; once set it can change but not be emptied
  # (pass titles and filters show it).
  defp code_kept(:update, %{"code" => old}, proposed) when is_binary(old) and old != "" do
    if is_nil(Map.get(proposed, "code")),
      do:
        {:error,
         [
           F.error(
             "code",
             "#{old} is already used in pass titles and filters, so it can be changed but not removed."
           )
         ]},
      else: :ok
  end

  defp code_kept(_action, _previous, _proposed), do: :ok

  # Height and mask defaults; geometry numbers are stored as floats.
  defp geometry_defaults(document) do
    document =
      Map.update(document, "elevation_mask_deg", @default_mask_deg, &(&1 || @default_mask_deg))

    if is_nil(document["height_m"]) and not is_nil(document["latitude_deg"]),
      do: Map.put(document, "height_m", 0.0),
      else: Map.put_new(document, "height_m", nil)
  end

  defp floats(document) do
    Enum.reduce(~w(latitude_deg longitude_deg height_m elevation_mask_deg), document, fn key,
                                                                                         doc ->
      case doc[key] do
        value when is_integer(value) -> Map.put(doc, key, value * 1.0)
        _other -> Map.put_new(doc, key, nil)
      end
    end)
  end

  defp geometry_errors(document) do
    number(document, "latitude_deg", -90, 90, "Latitude", "−90 to 90°") ++
      number(document, "longitude_deg", -180, 180, "Longitude", "−180 to 180°") ++
      number(document, "height_m", -1000, 10_000, "Height", "−1,000 to 10,000 m") ++
      mask_errors(document["elevation_mask_deg"]) ++ paired(document)
  end

  defp number(document, key, min, max, label, range) do
    case document[key] do
      nil -> []
      value when is_number(value) and value >= min and value <= max -> []
      value when is_number(value) -> [F.error(key, "#{label} must be #{range}")]
      _other -> [F.error(key, "#{label} must be a number")]
    end
  end

  defp mask_errors(mask) when is_number(mask) and mask >= 0 and mask <= 89.9, do: []

  defp mask_errors(mask) when is_number(mask),
    do: [F.error("elevation_mask_deg", "Elevation mask must be 0 to 89.9°")]

  defp mask_errors(_mask), do: [F.error("elevation_mask_deg", "Elevation mask must be a number")]

  # Latitude and longitude come together; a height needs both.
  defp paired(document) do
    lat = document["latitude_deg"]
    lon = document["longitude_deg"]

    cond do
      is_nil(lat) and not is_nil(lon) ->
        [F.error("latitude_deg", "Enter the latitude too")]

      is_nil(lon) and not is_nil(lat) ->
        [F.error("longitude_deg", "Enter the longitude too")]

      is_nil(lat) and not is_nil(document["height_m"]) ->
        [F.error("height_m", "Enter the latitude and longitude too")]

      true ->
        []
    end
  end

  # A cleared field (empty or blank) means no code.
  defp blank_code(%{"code" => code} = document) when is_binary(code) do
    if String.trim(code) == "", do: Map.put(document, "code", nil), else: document
  end

  defp blank_code(document), do: document

  defp code_errors(%{"code" => code}) when is_binary(code) do
    if Regex.match?(~r/\A[A-Z0-9]{2,8}\z/, code),
      do: [],
      else: [F.error("code", "Use 2–8 capital letters or digits, like SVB")]
  end

  defp code_errors(%{"code" => nil}), do: []

  defp code_errors(%{"code" => _}),
    do: [F.error("code", "Use 2–8 capital letters or digits, like SVB")]

  defp code_errors(_document), do: []

  @impl true
  def stage_check(organization_id, mission_id, :delete, entity_id, deleting) do
    case uses(organization_id, mission_id, entity_id, deleting) do
      nil ->
        :ok

      uses ->
        {:error, {:in_use, %{entity: entity(organization_id, mission_id, entity_id), uses: uses}}}
    end
  end

  def stage_check(_organization_id, _mission_id, _action, _entity_id, _deleting), do: :ok

  # The same refusals for all the stations a stage archives, the uses asked once.
  @impl true
  def stage_checks(organization_id, mission_id, edits, deleting) do
    case for {:delete, id} <- edits, do: id do
      [] ->
        %{}

      ids ->
        uses =
          ActivationParticipants.uses(organization_id, mission_id, {:ground_station, ids},
            except: deleting
          )

        Map.new(ids, &{&1, stage_verdict(organization_id, mission_id, &1, Map.fetch!(uses, &1))})
    end
  end

  defp stage_verdict(organization_id, mission_id, id, uses) do
    case in_use(uses) do
      nil ->
        :ok

      in_use ->
        {:error, {:in_use, %{entity: entity(organization_id, mission_id, id), uses: in_use}}}
    end
  end

  defp entity(organization_id, mission_id, id) do
    name =
      case GroundStationStore.fetch_ground_station(organization_id, mission_id, id) do
        {:ok, station} -> station.display_name
        _gone -> nil
      end

    %{kind: "ground_station", id: id, name: name}
  end

  # nil when nothing uses it; otherwise every use (from the activation participants).
  defp uses(organization_id, mission_id, station_id, deleting \\ MapSet.new()) do
    organization_id
    |> ActivationParticipants.uses(mission_id, {:ground_station, [station_id]}, except: deleting)
    |> Map.fetch!(station_id)
    |> in_use()
  end

  defp in_use(uses),
    do: if(Enum.any?(uses, fn {_kind, %{count: count}} -> count > 0 end), do: uses)

  @impl true
  def write(organization_id, mission_id, :create, id, nil, proposed, _options) do
    station = new_station(organization_id, mission_id, id, proposed)

    if station.location,
      do: :ok = StationGeometry.stage_recompute(organization_id, mission_id, [id])

    stored(GroundStationStore.persist_ground_station(organization_id, station))
  end

  def write(organization_id, mission_id, :update, id, previous, proposed, _options) do
    if StationGeometry.changed?(previous, proposed),
      do: :ok = StationGeometry.stage_recompute(organization_id, mission_id, [id])

    attrs = %{
      display_name: proposed["display_name"],
      code: proposed["code"],
      provider: proposed["provider"],
      region: proposed["region"],
      metadata: proposed["metadata"],
      location: location(proposed),
      elevation_mask_deg: proposed["elevation_mask_deg"] || @default_mask_deg
    }

    stored(GroundStationStore.update_ground_station(organization_id, mission_id, id, attrs))
  end

  def write(organization_id, mission_id, :delete, id, _previous, nil, _options) do
    case GroundStationStore.archive_ground_station(organization_id, mission_id, id) do
      {:ok, _station} ->
        # Its passes go: the station run finds it archived.
        :ok = StationGeometry.stage_recompute(organization_id, mission_id, [id])
        {:ok, nil, []}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # The whole consecutive run of stations is checked and written together (QA-13001): the stations
  # that hold a reference are read once, the rows go in one statement per kind of write, and an op
  # sees what the ones before it in the run would have written.
  @impl true
  def batchable?(_op), do: true

  @impl true
  def load_batch(organization_id, mission_id, ids),
    do: {load(organization_id, mission_id, ids), nil}

  @impl true
  def write_batch(organization_id, mission_id, transitions, _context) do
    uses = batch_uses(organization_id, mission_id, transitions)
    checks = Enum.map(transitions, &batch_check(organization_id, mission_id, &1, uses))

    verdicts =
      GroundStationBatch.validate_references(
        organization_id,
        mission_id,
        Enum.map(checks, & &1.change)
      )

    checks
    |> Enum.zip(verdicts)
    |> Enum.map(&batch_status/1)
    |> store_batch(organization_id, mission_id)
  end

  # What uses each station this run archives, asked once for all of them.
  defp batch_uses(organization_id, mission_id, transitions) do
    case for %{action: :delete, id: id} <- transitions, do: id do
      [] ->
        %{}

      ids ->
        organization_id
        |> ActivationParticipants.uses(mission_id, {:ground_station, ids})
        |> Map.new(fn {id, uses} -> {id, in_use(uses)} end)
    end
  end

  # The change as `validate/6` sees it: refused outright, or a station (or an archive) whose
  # reference keys the run checks.
  defp batch_check(organization_id, mission_id, %{action: :delete} = change, uses) do
    case in_use_errors(change.id, change.current, Map.get(uses, change.id)) do
      nil ->
        station = new_station(organization_id, mission_id, change.id, change.current)
        archived = %{station | lifecycle_state: :archived}

        archived = %{
          archived
          | metadata: Map.put(station.metadata, "archived_at", DateTime.utc_now())
        }

        batch(change, :remove, archived, station)

      errors ->
        refused(change, errors)
    end
  end

  defp batch_check(organization_id, mission_id, change, _uses) do
    case code_kept(change.action, change.current, change.proposed) do
      :ok ->
        previous =
          change.current && new_station(organization_id, mission_id, change.id, change.current)

        station = new_station(organization_id, mission_id, change.id, change.proposed)
        batch(change, :put, station, previous)

      {:error, errors} ->
        refused(change, errors)
    end
  end

  defp batch(change, check, station, previous) do
    %{
      transition: change,
      refusal: nil,
      change: %{id: change.id, check: check, station: station, previous: previous}
    }
  end

  defp refused(change, errors) do
    %{
      transition: change,
      refusal: errors,
      change: %{id: change.id, check: :skip, station: nil, previous: nil}
    }
  end

  defp batch_status({%{refusal: nil} = check, :ok}), do: {:valid, check}
  defp batch_status({%{refusal: nil}, {:error, errors}}), do: {:invalid, errors}
  defp batch_status({%{refusal: errors}, _verdict}), do: {:invalid, errors}

  # Writes the changes that passed, stopping at the first the store refuses (nothing after it is
  # written or reported, as when the ops run one by one).
  defp store_batch(statuses, organization_id, mission_id) do
    planned = plan_writes(statuses, organization_id, mission_id)
    written = for {:valid, check} <- planned, do: check
    creates = for %{change: %{check: :put, previous: nil, station: s}} <- written, do: s

    updates =
      for %{change: %{check: :put, previous: previous, station: s}} <- written,
          previous != nil,
          do: with_default_mask(s)

    archives = for %{change: %{check: :remove, station: s}} <- written, do: s

    GroundStationStore.with_reference_lock(mission_id, fn ->
      :ok = stage_geometry(organization_id, mission_id, written)
      # Archives and edits first, in order: they free the codes a later create may take (the
      # unique code index sees each row as it is written).
      :ok = GroundStationBatch.update(archives ++ updates)
      {:ok, inserted} = GroundStationBatch.insert(organization_id, mission_id, creates)
      {:ok, outcomes(planned, inserted)}
    end)
  end

  # Each status in order, ending at the first write the store would refuse.
  defp plan_writes(statuses, organization_id, mission_id) do
    mission =
      if Enum.any?(statuses, &match?({:valid, %{change: %{previous: nil}}}, &1)),
        do: Missions.fetch_mission(organization_id, mission_id),
        else: {:ok, nil}

    statuses
    |> Enum.reduce_while([], fn
      {:invalid, _errors} = status, planned ->
        {:cont, [status | planned]}

      {:valid, check} = status, planned ->
        case refused_write(check, mission) do
          nil -> {:cont, [status | planned]}
          reason -> {:halt, [{:error, reason} | planned]}
        end
    end)
    |> Enum.reverse()
  end

  # What `write/7` would answer with an error: the mission is gone, or the row rules refuse.
  defp refused_write(%{change: %{previous: nil}}, {:error, reason}), do: reason

  defp refused_write(%{change: %{station: station}}, _mission) do
    changeset = GroundStationRow.changeset(station)
    if changeset.valid?, do: nil, else: changeset
  end

  defp stage_geometry(organization_id, mission_id, written) do
    ids =
      for %{transition: transition, change: change} <- written,
          geometry?(transition, change),
          do: change.id

    if ids == [], do: :ok, else: StationGeometry.stage_recompute(organization_id, mission_id, ids)
  end

  defp geometry?(%{action: :create}, %{station: station}), do: station.location != nil

  defp geometry?(%{action: :update} = transition, _change),
    do: StationGeometry.changed?(transition.current, transition.proposed)

  defp geometry?(%{action: :delete}, _change), do: true

  # One outcome per status, up to the first write that failed.
  defp outcomes(planned, inserted) do
    planned
    |> Enum.reduce_while([], fn status, outcomes ->
      case outcome(status, inserted) do
        {:error, _reason} = error -> {:halt, [error | outcomes]}
        outcome -> {:cont, [outcome | outcomes]}
      end
    end)
    |> Enum.reverse()
  end

  defp outcome({:invalid, errors}, _inserted), do: {:invalid, errors}
  defp outcome({:error, reason}, _inserted), do: {:error, reason}
  defp outcome({:valid, %{change: %{check: :remove}}}, _inserted), do: {:ok, nil}

  defp outcome({:valid, %{change: %{previous: nil, id: id}}}, inserted) do
    case Map.fetch(inserted, id) do
      {:ok, station} -> {:ok, document(station)}
      :error -> {:error, :ground_station_not_found}
    end
  end

  defp outcome({:valid, %{change: %{station: station}}}, _inserted),
    do: {:ok, document(with_default_mask(station))}

  defp with_default_mask(station),
    do: %{station | elevation_mask_deg: station.elevation_mask_deg || @default_mask_deg}

  @impl true
  def summary(:create, nil, proposed), do: "Add ground station #{proposed["display_name"]}"
  def summary(:delete, previous, nil), do: "Archive ground station #{previous["display_name"]}"
  def summary(:update, previous, _proposed), do: "Edit ground station #{previous["display_name"]}"

  @impl true
  def runtime_impact(_action, _previous, _proposed), do: :none

  defp stored({:ok, station}), do: {:ok, document(station), []}
  defp stored({:error, reason}), do: {:error, reason}

  defp new_station(organization_id, mission_id, id, proposed) do
    GroundStation.new(%{
      ground_station_id: id,
      organization_id: organization_id,
      mission_id: mission_id,
      display_name: proposed["display_name"],
      code: proposed["code"],
      provider: proposed["provider"],
      region: proposed["region"],
      metadata: proposed["metadata"],
      location: location(proposed),
      elevation_mask_deg: proposed["elevation_mask_deg"]
    })
  end

  defp document(%GroundStation{} = station) do
    location = station.location || %{}

    %{
      "display_name" => station.display_name,
      "code" => station.code,
      "provider" => station.provider,
      "region" => station.region,
      "metadata" => station.metadata || %{},
      "latitude_deg" => Map.get(location, :latitude_deg),
      "longitude_deg" => Map.get(location, :longitude_deg),
      "height_m" => Map.get(location, :height_m),
      "elevation_mask_deg" => station.elevation_mask_deg
    }
  end

  defp location(%{"latitude_deg" => lat, "longitude_deg" => lon, "height_m" => height})
       when is_number(lat) and is_number(lon) and is_number(height),
       do: %{latitude_deg: lat * 1.0, longitude_deg: lon * 1.0, height_m: height * 1.0}

  defp location(_document), do: nil
end
