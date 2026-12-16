defmodule Cadence.Management.SourceEndpoints.ConfigKind do
  @moduledoc """
  Reviews and applies changes to existing source endpoints: the relay declaration and the
  provider spacecraft reference (`source_ref`, the provider's name for the spacecraft that
  scheduling sends; #1191). Endpoints are created and retired by their own paths.
  """

  @behaviour Cadence.Platform.ConfigKind

  alias Cadence.Management.SourceEndpoints
  alias Cadence.Management.Spacecraft.SpacecraftStore
  alias Cadence.Platform.ConfigFields, as: Fields

  @kind "source_endpoint"
  @fields ~w(relay source_ref display_name spacecraft_id)
  @editable ["relay", "relay.origin_spacecraft_ids", "source_ref"]
  @origin_path "relay.origin_spacecraft_ids"

  @impl true
  def kind, do: @kind

  @impl true
  def schema(_organization_id, _mission_id) do
    {:ok,
     [
       Fields.schema_field("source_ref", "Provider spacecraft reference", :string,
         help:
           "The provider's name for this spacecraft. Scheduling needs it to search and book passes."
       ),
       Fields.schema_field("relay.origin_spacecraft_ids", "Relay origin spacecraft", :json,
         help:
           "Spacecraft whose frames can arrive on this endpoint. Its own spacecraft is included automatically."
       )
     ]}
  end

  @impl true
  def id_prefix, do: @kind

  @impl true
  def translate(_organization_id, _mission_id, _previous, proposed, touched) do
    errors =
      for path <- touched,
          path not in @editable,
          do:
            Fields.error(
              path,
              "Only the relay declaration and the provider spacecraft reference can be changed here."
            )

    Fields.result(proposed, errors)
  end

  @impl true
  def load(organization_id, mission_id, ids) do
    organization_id
    |> SourceEndpoints.fetch_source_endpoints_by_ids(mission_id, ids)
    |> Map.new(fn {id, endpoint} -> {id, document(endpoint)} end)
  end

  @impl true
  def normalize(:update, _id, %{} = document) do
    with {:ok, relay} <- normalize_relay(document["relay"], document["spacecraft_id"]),
         {:ok, source_ref} <- normalize_source_ref(document["source_ref"]) do
      document
      |> Map.merge(%{"relay" => relay, "source_ref" => source_ref})
      |> Fields.result(Fields.only(document, @fields))
    end
  end

  def normalize(_action, _id, _document) do
    {:error, [Fields.error("relay", "Update the relay on an existing source endpoint.")]}
  end

  defp normalize_relay(nil, _endpoint_craft), do: {:ok, nil}

  defp normalize_relay(%{"origin_spacecraft_ids" => ids} = relay, endpoint_craft)
       when is_list(ids) and map_size(relay) == 1 do
    if Enum.all?(ids, &spacecraft_id?/1) do
      ids = ids |> Enum.reject(&(&1 == endpoint_craft)) |> Enum.uniq() |> Enum.sort()
      {:ok, %{"origin_spacecraft_ids" => ids}}
    else
      invalid_relay()
    end
  end

  defp normalize_relay(_value, _endpoint_craft), do: invalid_relay()

  defp spacecraft_id?(id), do: is_binary(id) and id != "" and String.trim(id) == id

  # The provider's name for the spacecraft: nil clears it, else 1–200 characters as written.
  defp normalize_source_ref(nil), do: {:ok, nil}

  defp normalize_source_ref(ref) when is_binary(ref) do
    trimmed = String.trim(ref)

    if trimmed != "" and String.length(trimmed) <= 200,
      do: {:ok, trimmed},
      else:
        {:error,
         [
           Fields.error(
             "source_ref",
             "Enter the provider's name for this spacecraft (1–200 characters)."
           )
         ]}
  end

  defp normalize_source_ref(_ref),
    do:
      {:error,
       [
         Fields.error(
           "source_ref",
           "Enter the provider's name for this spacecraft (1–200 characters)."
         )
       ]}

  defp invalid_relay do
    {:error, [Fields.error(@origin_path, "Enter a list of spacecraft IDs.")]}
  end

  @impl true
  def validate(organization_id, mission_id, :update, id, previous, proposed) do
    errors =
      for field <- ~w(display_name spacecraft_id),
          Map.get(previous, field) != Map.get(proposed, field),
          do:
            Fields.error(
              field,
              "Only the relay declaration and the provider spacecraft reference can be changed here."
            )

    errors_result(
      errors ++ source_ref_errors(organization_id, mission_id, id, previous, proposed)
    )
  end

  # A provider's name for a spacecraft is unique per spacecraft. Checked at stage, preview and
  # apply against stored endpoints, and again at write for an earlier op in the same set.
  defp source_ref_errors(organization_id, mission_id, id, previous, proposed) do
    if proposed["source_ref"] != previous["source_ref"],
      do: source_ref_conflicts(organization_id, mission_id, id, proposed),
      else: []
  end

  defp source_ref_conflicts(organization_id, mission_id, id, proposed) do
    ref = proposed["source_ref"]
    craft = proposed["spacecraft_id"]

    cond do
      SourceEndpoints.source_ref_taken?(organization_id, mission_id, craft, ref, id) ->
        [source_ref_taken()]

      holder = managed_holder(organization_id, mission_id, id, craft, ref) ->
        [source_ref_used_by(organization_id, mission_id, holder)]

      true ->
        []
    end
  end

  # Only a managed endpoint's ref is the provider's name for its spacecraft (#1191).
  defp managed_holder(organization_id, mission_id, id, craft, ref) do
    if is_binary(craft) and id == SourceEndpoints.managed_source_endpoint_id(craft),
      do: SourceEndpoints.managed_source_ref_holder(organization_id, mission_id, craft, ref)
  end

  defp source_ref_used_by(organization_id, mission_id, spacecraft_id) do
    name =
      case SpacecraftStore.fetch_spacecraft(organization_id, mission_id, spacecraft_id) do
        {:ok, craft} -> craft.display_name || spacecraft_id
        _missing -> spacecraft_id
      end

    "source_ref"
    |> Fields.error("#{name} already uses this provider name.")
    |> Map.merge(%{
      code: :source_ref_used_by_spacecraft,
      details: %{spacecraft_id: spacecraft_id, spacecraft_name: name}
    })
  end

  defp source_ref_taken do
    Map.put(
      Fields.error(
        "source_ref",
        "Another source endpoint of this spacecraft already uses this provider reference."
      ),
      :code,
      :source_ref_taken
    )
  end

  # Validate the final origin sets once, before the transaction commits. A later spacecraft
  # op in the same set can change a SCID, and several relays can name the same spacecraft.
  @impl true
  def finalize(organization_id, mission_id, entries) do
    changed = for %{kind: @kind, proposed: proposed} <- entries, do: proposed

    with :ok <- validate_origin_sets(organization_id, mission_id, changed) do
      {:ok, [], []}
    end
  end

  defp validate_origin_sets(organization_id, mission_id, documents) do
    sets =
      for %{"relay" => %{"origin_spacecraft_ids" => ids}} = doc <- documents,
          do: origins(doc, ids)

    all_ids = sets |> Enum.flat_map(& &1) |> Enum.uniq()

    with {:ok, crafts} <-
           SpacecraftStore.fetch_spacecrafts_in_batches(organization_id, mission_id, all_ids) do
      sets |> Enum.flat_map(&origin_errors(&1, crafts)) |> errors_result()
    end
  end

  defp origins(%{"spacecraft_id" => craft}, ids) when is_binary(craft) and craft != "",
    do: Enum.uniq([craft | ids])

  defp origins(_document, ids), do: ids

  defp origin_errors(ids, crafts) do
    scoped = Map.take(crafts, ids)

    cond do
      map_size(scoped) != length(ids) ->
        [
          origin_error(
            :relay_origin_not_in_mission,
            "Every relay spacecraft must belong to this mission."
          )
        ]

      Enum.any?(scoped, fn {_id, spacecraft} -> is_nil(spacecraft.scid) end) ->
        [origin_error(:relay_origin_without_scid, "Every relay spacecraft must have a SCID.")]

      true ->
        []
    end
  end

  defp origin_error(code, message), do: Map.put(Fields.error(@origin_path, message), :code, code)
  defp errors_result([]), do: :ok
  defp errors_result(errors), do: {:error, errors}

  @impl true
  def write(organization_id, mission_id, :update, id, _previous, proposed, _options) do
    relay = enabled_relay(proposed["relay"])

    with :ok <- source_ref_free(organization_id, mission_id, id, proposed),
         {:ok, _endpoint} <- SourceEndpoints.write_relay(organization_id, mission_id, id, relay),
         {:ok, endpoint} <-
           SourceEndpoints.write_source_ref(
             organization_id,
             mission_id,
             id,
             proposed["source_ref"]
           ) do
      {:ok, document(endpoint), []}
    end
  end

  # Inside the apply transaction, so an earlier op of the same set is visible.
  defp source_ref_free(organization_id, mission_id, id, proposed) do
    case source_ref_conflicts(organization_id, mission_id, id, proposed) do
      [] -> :ok
      errors -> {:error, errors}
    end
  end

  @impl true
  def summary(:update, previous, proposed) do
    cond do
      previous["relay"] != proposed["relay"] and enabled_relay(proposed["relay"]) ->
        "Change relay origin spacecraft"

      previous["relay"] != proposed["relay"] ->
        "Remove relay declaration"

      true ->
        "Change provider spacecraft reference"
    end
  end

  defp enabled_relay(%{"origin_spacecraft_ids" => [_ | _]} = relay), do: relay
  defp enabled_relay(_relay), do: nil

  @impl true
  def runtime_impact(:update, _previous, _proposed), do: :generation

  defp document(endpoint) do
    %{
      "display_name" => endpoint.display_name || endpoint.source_ref,
      "spacecraft_id" => endpoint.spacecraft_id,
      "source_ref" => endpoint.source_ref,
      "relay" => endpoint.relay
    }
  end
end
