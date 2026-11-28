defmodule Cadence.Reads.ProviderArchiveAttention do
  @moduledoc "One attention item per provider with bookings abandoned during archive."

  alias Cadence.Contacts.ProviderArchiveReservations

  def source, do: "provider_archive"

  def items(org, mission) do
    org
    |> ProviderArchiveReservations.abandoned_groups(mission)
    |> Enum.map(fn {provider_id, [first | _rest] = passes} ->
      evidence = first.abandonment
      {:ok, at, _offset} = DateTime.from_iso8601(evidence["recorded_at"])
      name = evidence["provider_name"]

      %{
        id: provider_id,
        source: source(),
        conflict: "abandoned_by_archive",
        state: "open",
        title: "Bookings left with archived provider #{name}",
        provider: %{id: provider_id, name: name},
        reservation_count: length(passes),
        passes: Enum.map(passes, &Map.drop(&1, [:abandonment, :provider_id])),
        raised_at: at
      }
    end)
  end

  def counts(org, mission) do
    %{open: ProviderArchiveReservations.abandoned_provider_count(org, mission), acknowledged: 0}
  end

  def resolved_since(_org, _mission, _since), do: []
end
