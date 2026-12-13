defmodule Cadence.Reads.ProviderArchiveAttention do
  @moduledoc "One attention item per provider until the last abandoned booking's window ends."

  alias Cadence.Control.Contacts.ProviderArchiveReservations

  def source, do: "provider_archive"

  def items(org, mission, now \\ DateTime.utc_now()) do
    org
    |> ProviderArchiveReservations.abandoned_groups(mission, now)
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
        reservation_count: first.reservation_count,
        passes:
          Enum.map(
            passes,
            &Map.drop(&1, [:abandonment, :provider_id, :reservation_count, :position])
          ),
        raised_at: at
      }
    end)
  end

  def counts(org, mission, now \\ DateTime.utc_now()) do
    %{
      open: ProviderArchiveReservations.abandoned_provider_count(org, mission, now),
      acknowledged: 0
    }
  end

  def resolved_since(org, mission, since, now \\ DateTime.utc_now()) do
    for {provider_id, expired_at} <-
          ProviderArchiveReservations.expired_abandonments(org, mission, since, now) do
      %{
        id: provider_id,
        source: source(),
        resolved_by: %{"kind" => "system"},
        action: "expired",
        resolved_at: expired_at
      }
    end
  end
end
