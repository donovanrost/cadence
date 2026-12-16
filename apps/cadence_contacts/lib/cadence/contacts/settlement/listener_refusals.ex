defmodule Cadence.Contacts.Settlement.ListenerRefusals do
  @moduledoc """
  What the contact record keeps of listener refusals (DECISIONS #87, ux U50): the settler records
  each adapter's refusal window in the contact's `metadata["listener_refusal"]` at LOS
  (`settlement_document/2`), so the resolution and the count outlive the adapter, and
  `second_connections_refused/3` answers for one contact, live while it runs and recorded after.
  The attention item built from the live windows is `Cadence.Contacts.ListenerRefusalAttention`.
  """

  alias Cadence.Contacts.Schedule.ContactStore
  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.Contacts.Schedule.Runtime

  @metadata_key "listener_refusal"

  @doc """
  The contact's refusals as its settler records them at LOS, `%{provider_binding_id => doc}`
  (nil when there are no listener records). An open window is resolved `ended` at `now`.
  """
  @spec settlement_document([map()], DateTime.t()) :: map() | nil
  def settlement_document([], _now), do: nil

  def settlement_document(adapters, %DateTime{} = now) do
    Map.new(adapters, fn adapter ->
      window = adapter.refusals

      {adapter.provider_binding_id,
       %{
         "path_id" => adapter.path_id,
         "second_connections_refused" => adapter.second_connections_refused,
         "shared_with" => adapter.shared_with,
         "refused_count" => window && window.count,
         "first_at" => window && iso(window.first_at),
         "last_at" => window && iso(window.last_at),
         "last" => window && last_document(window.last),
         "resolution" => window && resolution_document(window.resolved, now)
       }}
    end)
  end

  @doc """
  Second connections refused for the contact (ux U50 Technical details): the live count while it
  runs, else what its settler recorded at LOS, else nil (no listener record, or a live count
  lost to a restart before it settled).
  """
  @spec second_connections_refused(binary(), binary(), binary()) :: non_neg_integer() | nil
  def second_connections_refused(org, mission, realized_contact_id) do
    case Runtime.listener_refusals(mission, realized_contact_id) do
      [_ | _] = live ->
        live |> Enum.map(& &1.second_connections_refused) |> Enum.sum()

      [] ->
        recorded_second_connections(org, mission, realized_contact_id)
    end
  end

  defp recorded_second_connections(org, mission, realized_contact_id) do
    case ContactStore.fetch_realized(org, mission, realized_contact_id) do
      {:ok, %RealizedContact{metadata: %{@metadata_key => %{} = by_binding}}} ->
        by_binding
        |> Map.values()
        |> Enum.map(&(&1["second_connections_refused"] || 0))
        |> Enum.sum()

      _none ->
        nil
    end
  end

  defp last_document(last) do
    %{
      "reason" => last.reason,
      "scid" => last.scid,
      "peer" => last.peer,
      "at" => iso(last.at),
      "own_quiet_since" => iso(last[:own_quiet_since])
    }
  end

  defp resolution_document(nil, now), do: %{"action" => "ended", "at" => iso(now)}

  defp resolution_document(%{action: action, at: at}, _now),
    do: %{"action" => action, "at" => iso(at)}

  defp iso(nil), do: nil
  defp iso(%DateTime{} = at), do: DateTime.to_iso8601(at)
end
