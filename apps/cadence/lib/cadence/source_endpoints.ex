defmodule Cadence.SourceEndpoints do
  @moduledoc """
  Persistence and ingress-resolution boundary for mission-owned source
  endpoints.
  """

  alias Cadence.Platform.ScopedReadUpdates

  import Ecto.Query

  alias Ecto.Changeset

  alias Cadence.Ids
  alias Cadence.Ingress.RawEvidence
  alias Cadence.Listing
  alias Cadence.Missions
  alias Cadence.Persistence.{BulkInsert, BulkLookup, JsonDocument}
  alias Cadence.Repo
  alias Cadence.SourceEndpoints.{SourceEndpoint, SourceEndpointRow}
  alias Cadence.Spacecraft
  alias Cadence.SpacecraftStore

  @natural_conflict_target {:unsafe_fragment,
                            "(mission_id, COALESCE(spacecraft_id, ''), source_ref) " <>
                              "WHERE source_ref IS NOT NULL"}

  @doc """
  Creates an endpoint with a server-generated ID. A source reference identifies
  an endpoint within its mission and spacecraft scope. A repeated reference
  returns the stored endpoint, including its original editable attributes.
  """
  @spec create_source_endpoint(binary(), binary(), map()) ::
          {:ok, SourceEndpoint.t()} | {:error, term()}
  def create_source_endpoint(organization_id, mission_id, attrs)
      when is_binary(organization_id) and is_binary(mission_id) and is_map(attrs) do
    if Map.has_key?(attrs, :source_endpoint_id) or Map.has_key?(attrs, "source_endpoint_id") do
      {:error, :source_endpoint_id_server_generated}
    else
      attrs
      |> Map.take([:spacecraft_id, :source_ref, :scid, :display_name, :metadata])
      |> Map.merge(%{organization_id: organization_id, mission_id: mission_id})
      |> SourceEndpoint.new()
      |> create_endpoint()
      |> notify_configuration_change()
    end
  end

  defp create_endpoint(%SourceEndpoint{} = endpoint) do
    with {:ok, _mission} <- Missions.fetch_mission(endpoint.organization_id, endpoint.mission_id),
         :ok <- validate_spacecraft_reference(endpoint) do
      changeset = SourceEndpointRow.changeset(endpoint)

      case Changeset.get_field(changeset, :source_ref) do
        nil ->
          changeset |> Repo.insert() |> decode_insert()

        reference ->
          insert_or_fetch_reference(changeset, endpoint, reference)
      end
    end
  end

  defp insert_or_fetch_reference(changeset, endpoint, reference) do
    with {:ok, _row} <-
           Repo.insert(changeset,
             on_conflict: :nothing,
             conflict_target: @natural_conflict_target
           ) do
      spacecraft_id = Changeset.get_field(changeset, :spacecraft_id) || ""

      SourceEndpointRow
      |> where(
        [row],
        row.organization_id == ^endpoint.organization_id and
          row.mission_id == ^endpoint.mission_id and
          fragment("COALESCE(?, '')", row.spacecraft_id) == ^spacecraft_id and
          row.source_ref == ^reference
      )
      |> Repo.one()
      |> case do
        %SourceEndpointRow{} = row -> {:ok, SourceEndpointRow.to_domain(row)}
        nil -> {:error, :source_endpoint_not_found}
      end
    end
  end

  defp decode_insert({:ok, %SourceEndpointRow{} = row}),
    do: {:ok, SourceEndpointRow.to_domain(row)}

  defp decode_insert({:error, reason}), do: {:error, reason}

  @doc "The ids among `ids` that exist as the mission's source endpoints (one query)."
  @spec existing_source_endpoint_ids(binary(), [binary()]) :: [binary()]
  def existing_source_endpoint_ids(mission_id, ids) when is_binary(mission_id) and is_list(ids) do
    SourceEndpointRow
    |> where([row], row.mission_id == ^mission_id and row.source_endpoint_id in ^ids)
    |> select([row], row.source_endpoint_id)
    |> Repo.all()
  end

  @spec fetch_source_endpoint(binary(), binary()) :: {:ok, SourceEndpoint.t()} | {:error, term()}
  def fetch_source_endpoint(mission_id, source_endpoint_id)
      when is_binary(mission_id) and is_binary(source_endpoint_id) do
    case Repo.get_by(SourceEndpointRow,
           mission_id: mission_id,
           source_endpoint_id: source_endpoint_id
         ) do
      nil -> {:error, :source_endpoint_not_found}
      %SourceEndpointRow{} = row -> {:ok, SourceEndpointRow.to_domain(row)}
    end
  end

  @spec fetch_source_endpoint(binary(), binary(), binary()) ::
          {:ok, SourceEndpoint.t()} | {:error, term()}
  def fetch_source_endpoint(organization_id, mission_id, source_endpoint_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(source_endpoint_id) do
    case Repo.get_by(SourceEndpointRow,
           organization_id: organization_id,
           mission_id: mission_id,
           source_endpoint_id: source_endpoint_id
         ) do
      nil -> {:error, :source_endpoint_not_found}
      %SourceEndpointRow{} = row -> {:ok, SourceEndpointRow.to_domain(row)}
    end
  end

  @doc false
  def write_relay(organization_id, mission_id, id, relay) do
    saved = if relay, do: JsonDocument.wrap_value(relay)

    query =
      from(row in SourceEndpointRow,
        where:
          row.organization_id == ^organization_id and row.mission_id == ^mission_id and
            row.source_endpoint_id == ^id,
        select: row
      )

    case Repo.update_all(query, set: [relay: saved]) do
      {1, [%SourceEndpointRow{} = row]} -> {:ok, SourceEndpointRow.to_domain(row)}
      {0, []} -> {:error, :source_endpoint_not_found}
    end
  end

  @doc """
  Whether another endpoint of the same spacecraft already uses `source_ref`. A provider's name
  for a spacecraft is unique per spacecraft (`mission_source_endpoints_reference_idx`).
  """
  def source_ref_taken?(_organization_id, _mission_id, _spacecraft_id, nil, _except_id), do: false

  def source_ref_taken?(organization_id, mission_id, spacecraft_id, source_ref, except_id) do
    SourceEndpointRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.source_ref == ^source_ref and row.source_endpoint_id != ^except_id
    )
    |> same_spacecraft(spacecraft_id)
    |> Repo.exists?()
  end

  @doc """
  The other spacecraft whose managed endpoint already carries `source_ref` as its provider
  name, or nil. A provider identifies a spacecraft by this name, so two spacecraft of a
  mission sharing one could book or route one craft's passes as the other's.
  """
  def managed_source_ref_holder(_organization_id, _mission_id, _spacecraft_id, nil), do: nil

  def managed_source_ref_holder(organization_id, mission_id, spacecraft_id, source_ref) do
    prefix = managed_source_endpoint_id("")

    SourceEndpointRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.source_ref == ^source_ref and like(row.source_endpoint_id, ^(prefix <> "%")) and
        row.spacecraft_id != ^spacecraft_id
    )
    |> select([row], row.spacecraft_id)
    |> limit(1)
    |> Repo.one()
  end

  defp same_spacecraft(query, nil), do: where(query, [row], is_nil(row.spacecraft_id))
  defp same_spacecraft(query, id), do: where(query, [row], row.spacecraft_id == ^id)

  @doc false
  def write_source_ref(organization_id, mission_id, id, source_ref) do
    query =
      from(row in SourceEndpointRow,
        where:
          row.organization_id == ^organization_id and row.mission_id == ^mission_id and
            row.source_endpoint_id == ^id,
        select: row
      )

    case Repo.update_all(query, set: [source_ref: source_ref]) do
      {1, [%SourceEndpointRow{} = row]} -> {:ok, SourceEndpointRow.to_domain(row)}
      {0, []} -> {:error, :source_endpoint_not_found}
    end
  end

  @spec list_source_endpoints(binary()) :: [SourceEndpoint.t()]
  def list_source_endpoints(mission_id) when is_binary(mission_id) do
    list_source_endpoints(mission_id, [])
  end

  @spec list_source_endpoints(binary(), keyword()) :: [SourceEndpoint.t()]
  def list_source_endpoints(mission_id, opts) when is_binary(mission_id) and is_list(opts) do
    SourceEndpointRow
    |> where([row], row.mission_id == ^mission_id)
    |> maybe_filter_spacecraft(Keyword.get(opts, :spacecraft_id))
    |> order_by([row], asc: row.source_endpoint_id)
    |> Repo.all()
    |> Enum.map(&SourceEndpointRow.to_domain/1)
  end

  @spec list_source_endpoints(binary(), binary()) :: [SourceEndpoint.t()]
  def list_source_endpoints(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    list_source_endpoints(organization_id, mission_id, [])
  end

  @spec list_source_endpoints(binary(), binary(), keyword()) :: [SourceEndpoint.t()]
  def list_source_endpoints(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    SourceEndpointRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> maybe_filter_spacecraft(Keyword.get(opts, :spacecraft_id))
    |> order_by([row], asc: row.source_endpoint_id)
    |> Repo.all()
    |> Enum.map(&SourceEndpointRow.to_domain/1)
  end

  @doc "Mission endpoints for the requested spacecraft, grouped by spacecraft in endpoint order."
  def list_source_endpoints_for_spacecrafts(_org, _mission, []), do: %{}

  def list_source_endpoints_for_spacecrafts(organization_id, mission_id, spacecraft_ids) do
    from(row in SourceEndpointRow,
      where:
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.spacecraft_id in ^spacecraft_ids,
      order_by: [asc: row.source_endpoint_id]
    )
    |> Repo.all()
    |> Enum.map(&SourceEndpointRow.to_domain/1)
    |> Enum.group_by(& &1.spacecraft_id)
  end

  @doc "Exact endpoints in a mission, keyed by source endpoint ID."
  def fetch_source_endpoints_by_ids(_org, _mission, []), do: %{}

  def fetch_source_endpoints_by_ids(organization_id, mission_id, ids) do
    from(row in SourceEndpointRow,
      where:
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.source_endpoint_id in ^ids
    )
    |> Repo.all()
    |> Map.new(&{&1.source_endpoint_id, SourceEndpointRow.to_domain(&1)})
  end

  @doc "Curated command target page; no endpoint metadata is returned."
  def command_targets_page(organization_id, mission_id, after_id, search) do
    entries =
      SourceEndpointRow
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.source_endpoint_id > ^after_id
      )
      |> apply_command_search(organization_id, mission_id, search)
      |> order_by([row], asc: row.source_endpoint_id)
      |> limit(26)
      |> select([row], %{
        id: row.source_endpoint_id,
        name: row.display_name,
        spacecraft_id: row.spacecraft_id,
        source_ref: row.source_ref,
        scid: row.scid
      })
      |> Repo.all()

    page = Enum.take(entries, 25)
    %{entries: page, next_after: if(length(entries) > 25, do: List.last(page).id, else: nil)}
  end

  @doc "Display names for a scoped set of endpoints, without loading endpoint metadata."
  def display_names(organization_id, mission_id, ids) when is_list(ids) do
    ids
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
    |> Enum.chunk_every(500)
    |> Enum.flat_map(fn chunk ->
      Repo.all(
        from(row in SourceEndpointRow,
          where:
            row.organization_id == ^organization_id and row.mission_id == ^mission_id and
              row.source_endpoint_id in ^chunk,
          select: {row.source_endpoint_id, row.display_name}
        )
      )
    end)
    |> Map.new()
  end

  @doc """
  The spacecraft each endpoint belongs to, for a scoped set of endpoints in one read:
  `%{source_endpoint_id => spacecraft_id}`; an unknown endpoint, or one with no spacecraft, is absent.
  """
  def spacecraft_ids(organization_id, mission_id, ids) when is_list(ids) do
    ids
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
    |> Enum.chunk_every(500)
    |> Enum.flat_map(fn chunk ->
      Repo.all(
        from(row in SourceEndpointRow,
          where:
            row.organization_id == ^organization_id and row.mission_id == ^mission_id and
              row.source_endpoint_id in ^chunk and not is_nil(row.spacecraft_id),
          select: {row.source_endpoint_id, row.spacecraft_id}
        )
      )
    end)
    |> Map.new()
  end

  @doc "Locks an exact bounded target through command preview or creation."
  def fetch_command_authoring_target(organization_id, mission_id, endpoint_id) do
    if Repo.in_transaction?() do
      SourceEndpointRow
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.source_endpoint_id == ^endpoint_id
      )
      |> where([row], fragment("octet_length(?::text)", row.metadata) <= 65_536)
      |> lock("FOR SHARE")
      |> Repo.one()
      |> case do
        nil -> {:error, :command_target_unavailable}
        row -> {:ok, SourceEndpointRow.to_domain(row)}
      end
    else
      {:error, :command_target_transaction_required}
    end
  end

  @doc """
  `fetch_command_authoring_target/3` for many endpoints in one read (a group validates every
  target at once): `%{endpoint_id => {:ok, target} | {:error, reason}}`, with the same targets
  locked `FOR SHARE`, under the same 64 KB metadata guard, and the same errors per endpoint
  (`:command_target_unavailable`, or `:command_target_transaction_required` outside a transaction).
  The rows are locked in endpoint-id order, so concurrent callers can't deadlock.
  """
  @spec fetch_command_authoring_targets(binary(), binary(), [binary()]) :: %{
          binary() => {:ok, SourceEndpoint.t()} | {:error, atom()}
        }
  def fetch_command_authoring_targets(organization_id, mission_id, endpoint_ids) do
    ids = endpoint_ids |> Enum.filter(&is_binary/1) |> Enum.uniq() |> Enum.sort()

    if Repo.in_transaction?() do
      found =
        ids
        |> Enum.chunk_every(500)
        |> Enum.flat_map(fn chunk ->
          SourceEndpointRow
          |> where(
            [row],
            row.organization_id == ^organization_id and row.mission_id == ^mission_id and
              row.source_endpoint_id in ^chunk
          )
          |> where([row], fragment("octet_length(?::text)", row.metadata) <= 65_536)
          |> order_by([row], asc: row.source_endpoint_id)
          |> lock("FOR SHARE")
          |> Repo.all()
        end)
        |> Map.new(&{&1.source_endpoint_id, SourceEndpointRow.to_domain(&1)})

      Map.new(ids, fn id ->
        {id,
         if(target = found[id], do: {:ok, target}, else: {:error, :command_target_unavailable})}
      end)
    else
      Map.new(ids, &{&1, {:error, :command_target_transaction_required}})
    end
  end

  @doc "Returns only spacecraft identities for explicitly referenced, scoped endpoints."
  def spacecraft_for_source_endpoints(organization_id, mission_id, ids) when is_list(ids) do
    ids
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
    |> Enum.chunk_every(500)
    |> Enum.flat_map(fn chunk ->
      SourceEndpointRow
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.source_endpoint_id in ^chunk
      )
      |> select([row], {row.source_endpoint_id, row.spacecraft_id})
      |> Repo.all()
    end)
    |> Map.new()
  end

  @doc "Returns one bounded page of mission source endpoints."
  @spec list_source_endpoints_page(binary(), binary(), keyword()) :: Listing.Page.t()
  def list_source_endpoints_page(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    %{page: page, page_size: page_size, offset: offset} = Listing.page_opts(opts)

    filtered =
      SourceEndpointRow
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id
      )
      |> available_to_spacecraft(Keyword.get(opts, :available_to_spacecraft))
      |> maybe_filter_spacecraft(Keyword.get(opts, :spacecraft_id))
      |> apply_search(Keyword.get(opts, :search))

    items =
      filtered
      |> order_by([row], asc: row.source_endpoint_id)
      |> limit(^page_size)
      |> offset(^offset)
      |> Repo.all()
      |> Enum.map(&SourceEndpointRow.to_domain/1)

    %Listing.Page{
      items: items,
      total_count: Repo.aggregate(filtered, :count),
      page: page,
      page_size: page_size
    }
  end

  defp available_to_spacecraft(query, nil), do: query

  defp available_to_spacecraft(query, spacecraft_id) when is_binary(spacecraft_id) do
    where(query, [row], is_nil(row.spacecraft_id) or row.spacecraft_id == ^spacecraft_id)
  end

  defp apply_search(query, nil), do: query
  defp apply_search(query, ""), do: query

  defp apply_search(query, search) when is_binary(search) do
    pattern = "%" <> Listing.escape_like(search) <> "%"

    where(
      query,
      [source_endpoint],
      ilike(source_endpoint.source_endpoint_id, ^pattern) or
        ilike(source_endpoint.spacecraft_id, ^pattern) or
        ilike(source_endpoint.display_name, ^pattern)
    )
  end

  defp apply_command_search(query, _, _, nil), do: query
  defp apply_command_search(query, _, _, ""), do: query

  defp apply_command_search(query, organization_id, mission_id, search) when is_binary(search) do
    pattern = "%" <> Listing.escape_like(search) <> "%"
    spacecraft = SpacecraftStore.display_name_ids_query(organization_id, mission_id, search)

    where(
      query,
      [endpoint],
      ilike(endpoint.source_endpoint_id, ^pattern) or
        ilike(endpoint.spacecraft_id, ^pattern) or
        ilike(endpoint.display_name, ^pattern) or
        ilike(endpoint.source_ref, ^pattern) or
        endpoint.spacecraft_id in subquery(spacecraft)
    )
  end

  @spec ensure_managed_source_endpoint(binary(), Spacecraft.t()) ::
          {:ok, SourceEndpoint.t()} | {:error, term()}
  def ensure_managed_source_endpoint(organization_id, %Spacecraft{} = spacecraft)
      when is_binary(organization_id) do
    source_endpoint_id = managed_source_endpoint_id(spacecraft.spacecraft_id)

    case Repo.get_by(SourceEndpointRow,
           organization_id: organization_id,
           mission_id: spacecraft.mission_id,
           source_endpoint_id: source_endpoint_id
         ) do
      %SourceEndpointRow{} = row ->
        update_managed_source_endpoint(row, organization_id, spacecraft, source_endpoint_id)

      nil ->
        persist_managed_source_endpoint(organization_id, spacecraft, source_endpoint_id)
    end
  end

  @doc "Ensures the runtime endpoints of one mission's prefetched spacecraft in batches."
  def ensure_managed_source_endpoints(organization_id, mission_id, spacecraft) do
    ids = Enum.map(spacecraft, &managed_source_endpoint_id(&1.spacecraft_id))

    metadata =
      SourceEndpointRow
      |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
      |> BulkLookup.by_id(:source_endpoint_id, ids)
      |> Map.new(fn row ->
        {row.source_endpoint_id, SourceEndpointRow.to_domain(row).metadata}
      end)

    changesets =
      Enum.zip_with(spacecraft, ids, fn craft, id ->
        organization_id
        |> managed_source_endpoint(craft, id, Map.get(metadata, id, %{}))
        |> SourceEndpointRow.changeset()
      end)

    on_conflict =
      from(row in SourceEndpointRow,
        where: row.organization_id == ^organization_id and row.mission_id == ^mission_id,
        update: [
          set: [
            # The provider spacecraft reference is set through the source endpoint kind and kept.
            spacecraft_id: fragment("EXCLUDED.spacecraft_id"),
            scid: fragment("EXCLUDED.scid"),
            display_name: fragment("EXCLUDED.display_name"),
            metadata: fragment("EXCLUDED.metadata")
          ]
        ]
      )

    case BulkInsert.changesets(SourceEndpointRow, changesets,
           on_conflict: on_conflict,
           conflict_target: :source_endpoint_id
         ) do
      {:ok, count} when count == length(ids) -> :ok
      {:ok, _count} -> {:error, :source_endpoint_not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec resolve_raw_evidence(RawEvidence.t()) :: {:ok, RawEvidence.t()} | {:error, term()}
  def resolve_raw_evidence(
        %RawEvidence{
          source_endpoint_ref: source_endpoint_ref,
          spacecraft_id: spacecraft_id
        } = raw_evidence
      )
      when is_binary(source_endpoint_ref) and source_endpoint_ref != "" and
             is_binary(spacecraft_id) and spacecraft_id != "" do
    {:ok, raw_evidence}
  end

  def resolve_raw_evidence(%RawEvidence{source_endpoint_ref: source_endpoint_ref} = raw_evidence)
      when is_binary(source_endpoint_ref) and source_endpoint_ref != "" do
    with {:ok, %SourceEndpoint{} = source_endpoint} <-
           fetch_source_endpoint(raw_evidence.mission_id, source_endpoint_ref) do
      {:ok, apply_source_endpoint(raw_evidence, source_endpoint)}
    end
  end

  def resolve_raw_evidence(%RawEvidence{} = raw_evidence) do
    case resolve_source_endpoint(raw_evidence) do
      {:ok, nil} ->
        {:ok, raw_evidence}

      {:ok, %SourceEndpoint{} = source_endpoint} ->
        {:ok, apply_source_endpoint(raw_evidence, source_endpoint)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp resolve_source_endpoint(
         %RawEvidence{
           mission_id: mission_id,
           protocol_family: protocol_family,
           raw: raw
         } = raw_evidence
       )
       when protocol_family in [:tm, :tm_transfer_frame] and is_binary(raw) and
              byte_size(raw) >= 2 do
    with {:ok, scid} <- transfer_frame_scid(raw) do
      case match_source_endpoints(mission_id, scid: scid) do
        {:ok, nil} -> resolve_source_ref_or_spacecraft(raw_evidence)
        result -> result
      end
    end
  end

  defp resolve_source_endpoint(%RawEvidence{
         mission_id: mission_id,
         source_ref: source_ref,
         spacecraft_id: spacecraft_id
       })
       when is_binary(source_ref) and source_ref != "" do
    resolve_source_ref_or_spacecraft(mission_id, source_ref, spacecraft_id)
  end

  defp resolve_source_endpoint(%RawEvidence{mission_id: mission_id, spacecraft_id: spacecraft_id})
       when is_binary(spacecraft_id) and spacecraft_id != "" do
    match_source_endpoints(mission_id, spacecraft_id: spacecraft_id)
  end

  defp resolve_source_endpoint(%RawEvidence{}), do: {:ok, nil}

  defp resolve_source_ref_or_spacecraft(%RawEvidence{
         mission_id: mission_id,
         source_ref: source_ref,
         spacecraft_id: spacecraft_id
       })
       when is_binary(source_ref) and source_ref != "" do
    resolve_source_ref_or_spacecraft(mission_id, source_ref, spacecraft_id)
  end

  defp resolve_source_ref_or_spacecraft(%RawEvidence{
         mission_id: mission_id,
         spacecraft_id: spacecraft_id
       })
       when is_binary(spacecraft_id) and spacecraft_id != "" do
    match_source_endpoints(mission_id, spacecraft_id: spacecraft_id)
  end

  defp resolve_source_ref_or_spacecraft(%RawEvidence{}), do: {:ok, nil}

  defp resolve_source_ref_or_spacecraft(mission_id, source_ref, spacecraft_id) do
    case match_source_endpoints(mission_id, source_ref: source_ref) do
      {:ok, %SourceEndpoint{} = source_endpoint} ->
        {:ok, source_endpoint}

      {:ok, nil} when is_binary(spacecraft_id) and spacecraft_id != "" ->
        match_source_endpoints(mission_id, spacecraft_id: spacecraft_id)

      {:ok, nil} ->
        {:ok, nil}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp match_source_endpoints(mission_id, criteria)
       when is_binary(mission_id) and is_list(criteria) do
    query =
      Enum.reduce(
        criteria,
        from(row in SourceEndpointRow, where: row.mission_id == ^mission_id),
        fn
          {:source_ref, source_ref}, query ->
            where(query, [row], row.source_ref == ^source_ref)

          {:spacecraft_id, spacecraft_id}, query ->
            where(query, [row], row.spacecraft_id == ^spacecraft_id)

          {:scid, scid}, query ->
            where(query, [row], row.scid == ^scid)
        end
      )

    case Repo.all(query) do
      [] ->
        {:ok, nil}

      [%SourceEndpointRow{} = row] ->
        {:ok, SourceEndpointRow.to_domain(row)}

      rows ->
        {:error,
         {:ambiguous_source_endpoint_resolution, Enum.map(rows, & &1.source_endpoint_id),
          criteria}}
    end
  end

  defp apply_source_endpoint(%RawEvidence{} = raw_evidence, %SourceEndpoint{} = source_endpoint) do
    %RawEvidence{
      raw_evidence
      | source_endpoint_ref: source_endpoint.source_endpoint_id,
        spacecraft_id: raw_evidence.spacecraft_id || source_endpoint.spacecraft_id
    }
  end

  defp transfer_frame_scid(<<_version::2, scid::10, _rest::bitstring>>), do: {:ok, scid}
  defp transfer_frame_scid(_raw), do: {:ok, nil}

  defp validate_spacecraft_reference(%SourceEndpoint{spacecraft_id: nil}), do: :ok
  defp validate_spacecraft_reference(%SourceEndpoint{spacecraft_id: ""}), do: :ok

  defp validate_spacecraft_reference(%SourceEndpoint{} = endpoint) do
    with {:ok, _spacecraft} <-
           SpacecraftStore.fetch_spacecraft(
             endpoint.organization_id,
             endpoint.mission_id,
             endpoint.spacecraft_id
           ),
         do: :ok
  end

  @doc "The id of the spacecraft's managed source endpoint, which every route materializes on."
  @spec managed_source_endpoint_id(binary()) :: binary()
  defdelegate managed_source_endpoint_id(spacecraft_id), to: Ids

  @doc "Returns the spacecraft ID encoded in a managed source endpoint ID."
  @spec spacecraft_id_from_managed_source_endpoint(term()) :: binary() | nil
  defdelegate spacecraft_id_from_managed_source_endpoint(endpoint_id), to: Ids

  defp update_managed_source_endpoint(
         %SourceEndpointRow{} = row,
         organization_id,
         spacecraft,
         source_endpoint_id
       ) do
    existing = SourceEndpointRow.to_domain(row)

    source_endpoint =
      organization_id
      |> managed_source_endpoint(spacecraft, source_endpoint_id, existing.metadata)
      |> Map.put(:source_ref, existing.source_ref)

    case row
         |> SourceEndpointRow.update_changeset(source_endpoint)
         |> Repo.update() do
      {:ok, %SourceEndpointRow{} = updated_row} -> {:ok, SourceEndpointRow.to_domain(updated_row)}
      {:error, %Changeset{} = changeset} -> {:error, changeset}
      {:error, reason} -> {:error, reason}
    end
  end

  defp persist_managed_source_endpoint(organization_id, spacecraft, source_endpoint_id) do
    source_endpoint =
      managed_source_endpoint(organization_id, spacecraft, source_endpoint_id, %{})

    with {:ok, _row} <-
           Repo.insert(SourceEndpointRow.changeset(source_endpoint),
             on_conflict: :nothing,
             conflict_target: :source_endpoint_id
           ) do
      fetch_source_endpoint(organization_id, spacecraft.mission_id, source_endpoint_id)
    end
  end

  defp managed_source_endpoint(organization_id, spacecraft, source_endpoint_id, metadata) do
    SourceEndpoint.new(%{
      source_endpoint_id: source_endpoint_id,
      organization_id: organization_id,
      mission_id: spacecraft.mission_id,
      spacecraft_id: spacecraft.spacecraft_id,
      scid: spacecraft.scid,
      display_name: spacecraft.display_name,
      metadata: Map.put(metadata || %{}, "managed_by", "spacecraft")
    })
  end

  defp maybe_filter_spacecraft(query, nil), do: query
  defp maybe_filter_spacecraft(query, ""), do: query

  defp maybe_filter_spacecraft(query, spacecraft_id) when is_binary(spacecraft_id) do
    where(query, [row], row.spacecraft_id == ^spacecraft_id)
  end

  defp notify_configuration_change({:ok, resource} = result),
    do:
      ScopedReadUpdates.publish_result(
        result,
        :spacecraft_configuration_changed,
        resource.organization_id,
        resource.mission_id
      )

  defp notify_configuration_change(result), do: result
end
