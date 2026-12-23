Code.require_file("rest_client.exs", __DIR__)

defmodule EarendilRouteChanges do
  @moduledoc "Stages the development fixtures' routing changes through the Console API."

  import EarendilRestClient, only: [request!: 3, request!: 4]

  @batch_size 300

  def sign_in(organization_id) do
    base = System.get_env("BASE_URL") || "http://127.0.0.1:#{System.get_env("PORT", "4001")}"
    email = System.fetch_env!("CADENCE_ADMIN_EMAIL")
    password = System.fetch_env!("CADENCE_ADMIN_PASSWORD")
    {client, _session} = EarendilRestClient.sign_in(base, email, password)
    {client, _session} = EarendilRestClient.select_organization(client, organization_id)
    client
  end

  def extra_route_ids(client, mission_id, profile_id) do
    {_client, profile} = request!(client, :get, "/missions/#{mission_id}/profiles/#{profile_id}")
    MapSet.new(profile["extra_routes"], & &1["route_id"])
  end

  def route(id, spacecraft_id, station_id, transport_id, name, purpose, downlink, uplink) do
    %{
      kind: "spacecraft_route",
      action: "create",
      entity_id: id,
      document: %{
        spacecraft_id: spacecraft_id,
        ground_station_id: station_id,
        transport_id: transport_id,
        display_name: name,
        purpose_label: purpose,
        downlink: downlink,
        uplink: uplink
      }
    }
  end

  def provider_ref_ops(sources, managed, expected_ref, fixture) do
    others =
      Enum.filter(sources, fn source ->
        source["source_endpoint_id"] != managed["source_endpoint_id"] and
          source["source_ref"] == expected_ref
      end)

    {old_fixtures, conflicts} =
      Enum.split_with(others, fn source ->
        get_in(source, ["metadata", "fixture"]) == fixture and
          source["display_name"] == "#{expected_ref} TT&C"
      end)

    if conflicts != [],
      do: raise("Provider reference #{expected_ref} belongs to another source endpoint")

    clears = Enum.map(old_fixtures, &source_ref_op(&1["source_endpoint_id"], nil))

    if managed["source_ref"] == expected_ref,
      do: clears,
      else: clears ++ [source_ref_op(managed["source_endpoint_id"], expected_ref)]
  end

  defp source_ref_op(id, value) do
    %{
      kind: "source_endpoint",
      action: "update",
      entity_id: id,
      changes: [%{path: "source_ref", value: value}]
    }
  end

  # A stored change set holds at most 1,000 ops (Cadence.Fleet.ChangeSets.Limits, QA-12701), so a
  # writer that can pass it submits a set before it is full and starts the next. `approve` is the
  # seed's second administrator approving the set in review; the last set is returned to the caller.
  @set_limit 1_000

  def set_limit, do: @set_limit

  @doc "Splits `ops` into the pieces one set takes: the first `room` ops, then `limit` at a time."
  @spec pieces([map()], integer(), pos_integer()) :: [[map()]]
  def pieces(ops, room, limit \\ @set_limit) do
    {first, rest} = Enum.split(ops, max(room, 0))
    [first | Enum.chunk_every(rest, limit)]
  end

  def submit(client, mission_id, name, summary, ops, approve \\ &no_approver/0)

  def submit(_client, _mission_id, _source, _summary, [], _approve), do: :applied

  def submit(client, mission_id, name, summary, ops, approve) do
    path = "/missions/#{mission_id}/config"
    source = %{"kind" => "dev_seed", "name" => name}
    {client, set} = current_set(client, path, source)

    case set do
      %{"id" => id, "state" => "in_review", "version" => version} ->
        {:in_review, id, version}

      _ ->
        missing = missing_ops(ops, set)
        pieces = pieces(missing, @set_limit - staged_count(set))
        client = stage_pieces(client, path, source, summary, pieces, approve)
        {client, set} = current_set(client, path, source)
        finish(client, path, summary, set)
    end
  end

  defp no_approver,
    do: raise("This change needs more than one change set and no approver was given")

  # Every piece but the last fills a set that is submitted and approved before the next starts.
  defp stage_pieces(client, path, source, summary, [last], _approve),
    do: stage(client, path, source, summary, last)

  defp stage_pieces(client, path, source, summary, [piece | rest], approve) do
    client = stage(client, path, source, summary, piece)
    {client, set} = current_set(client, path, source)
    {client, _result} = submit_set(client, path, summary, set)
    approve.()
    stage_pieces(client, path, source, summary, rest, approve)
  end

  defp finish(client, path, summary, set) do
    {_client, result} = submit_set(client, path, summary, set)

    case result do
      %{"state" => "in_review", "change_set_id" => id, "version" => version} ->
        {:in_review, id, version}

      %{"state" => "applied"} ->
        :applied
    end
  end

  defp submit_set(client, path, summary, set),
    do:
      request!(client, :post, "#{path}/change-sets/#{set["id"]}/submit", %{
        reason: summary,
        expected_version: set["version"]
      })

  defp staged_count(nil), do: 0

  defp staged_count(set),
    do: set["changes"] |> Enum.map(&length(&1["ops"])) |> Enum.sum()

  defp current_set(client, path, source) do
    {client, %{"change_set" => set}} = request!(client, :get, path)

    if set && Enum.any?(set["changes"], &(&1["source"] != source)) do
      raise "Change set #{set["id"]} contains other changes. Finish it in the console before rerunning the route seed."
    end

    {client, set}
  end

  defp missing_ops(ops, nil), do: ops

  defp missing_ops(ops, set) do
    staged =
      for change <- set["changes"], op <- change["ops"], into: MapSet.new(), do: op["entity_id"]

    Enum.reject(ops, &MapSet.member?(staged, &1.entity_id))
  end

  defp stage(client, path, source, summary, ops) do
    ops
    |> Enum.chunk_every(@batch_size)
    |> Enum.reduce(client, fn batch, client ->
      {client, _staged} =
        request!(client, :post, path <> "/stage", %{summary: summary, source: source, ops: batch})

      client
    end)
  end
end
