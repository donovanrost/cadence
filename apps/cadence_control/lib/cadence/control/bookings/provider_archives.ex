defmodule Cadence.Control.Bookings.ProviderArchives do
  @moduledoc """
  The reservation side of a mission provider's archive: which live reservations it holds, abandoning
  them under the archive lock, and the abandonments the console shows and fades out. The archive
  listener (`Cadence.Control.Execution.ProviderArchiveReservations`) cancels their contacts.
  """

  import Ecto.Query

  alias Cadence.Control.Bookings.Store.ProviderReservationRow
  alias Cadence.Control.Schedule.ContactStore
  alias Cadence.Management.FleetDirectory
  alias Cadence.Platform.Repo

  @sample_size 10
  @live_states ~w(requesting pending confirmed active unknown canceling)
  @provisional_sources ~w(provider_reservation_validation provider_reservation_reconciler attempt_resolution)

  @doc "Up to ten of the provider's live passes, soonest first, each with the `total` live."
  def live_sample(provider, now) do
    provider
    |> live_query(now)
    |> pass_order()
    |> limit(@sample_size)
    |> select_pass()
    |> select_merge([row], %{total: over(count(row.provider_reservation_id))})
    |> Repo.all()
  end

  @doc "Marks the provider's live reservations abandoned by the archive; their pass rows."
  def abandon_live(provider, audit) do
    live = live_query(provider, audit.at)

    evidence = %{
      "actor" => audit.actor,
      "reason" => audit.reason,
      "recorded_at" => DateTime.to_iso8601(audit.at),
      "provider_name" => provider.display_name
    }

    changes =
      from(row in live,
        update: [
          set: [
            lifecycle_state: "abandoned_by_archive",
            next_due_at: nil,
            updated_at: ^audit.at,
            metadata:
              fragment(
                "jsonb_set(?, '{value,archive_abandonment}', ?::jsonb)",
                row.metadata,
                type(^evidence, :map)
              )
          ]
        ]
      )

    {_count, passes} = Repo.update_all(select_pass(changes), [])
    passes
  end

  @doc "Counts open abandonments and samples up to ten passes per provider."
  def abandoned_groups(org, mission, now) do
    ranked =
      org
      |> open_abandonments(mission, now)
      |> select_pass()
      |> select_merge([row], %{
        provider_id: row.provider_id,
        abandonment: fragment("?->'value'->'archive_abandonment'", row.metadata),
        reservation_count: over(count(row.provider_reservation_id), :provider),
        position: over(row_number(), :sample)
      })
      |> windows([row],
        provider: [partition_by: row.provider_id],
        sample: [
          partition_by: row.provider_id,
          order_by: [row.starts_at, row.provider_reservation_id]
        ]
      )

    from(row in subquery(ranked),
      where: row.position <= ^@sample_size,
      order_by: [row.provider_id, row.position]
    )
    |> Repo.all()
    |> then(&named_passes(org, mission, &1))
    |> Enum.group_by(& &1.provider_id)
  end

  @doc "Counts providers with abandonments whose windows are still open."
  def abandoned_provider_count(org, mission, now) do
    org
    |> open_abandonments(mission, now)
    |> select([row], count(row.provider_id, :distinct))
    |> Repo.one()
  end

  @doc "Finds each group's last window end within the fade-out period."
  def expired_abandonments(org, mission, since, now) do
    open =
      org
      |> open_abandonments(mission, now)
      |> where([row], row.provider_id == parent_as(:ended).provider_id)

    ProviderReservationRow
    |> abandoned(org, mission)
    |> from(as: :ended)
    |> where([row], row.ends_at >= ^since and row.ends_at <= ^now)
    # A pass can still be running when archived after LOS. Its window never contributed an item.
    |> where(
      [row],
      row.ends_at >
        fragment(
          "(? #>> '{value,archive_abandonment,recorded_at}')::timestamptz AT TIME ZONE 'UTC'",
          row.metadata
        )
    )
    |> where(not exists(subquery(open)))
    |> group_by([row], row.provider_id)
    |> select([row], {row.provider_id, max(row.ends_at)})
    |> Repo.all()
  end

  defp open_abandonments(org, mission, now) do
    ProviderReservationRow
    |> abandoned(org, mission)
    |> where([row], row.ends_at > ^now)
  end

  defp live_query(provider, now) do
    running = ContactStore.active_realized_for_reservation()

    from(row in ProviderReservationRow,
      as: :reservation,
      where:
        row.organization_id == ^provider.organization_id and
          row.mission_id == ^provider.mission_id and row.provider_id == ^provider.provider_id,
      where:
        row.lifecycle_state in ^@live_states or
          (row.lifecycle_state == "failed" and
             fragment("?->'value'->>'source'", row.last_error_document) in ^@provisional_sources),
      where:
        row.ends_at > ^now or row.lifecycle_state == "active" or row.pass_phase == "pass" or
          exists(subquery(running))
    )
  end

  defp abandoned(query, org, mission) do
    where(
      query,
      [row],
      row.organization_id == ^org and row.mission_id == ^mission and
        row.lifecycle_state == "abandoned_by_archive"
    )
  end

  defp pass_order(query),
    do: order_by(query, [row], asc: row.starts_at, asc: row.provider_reservation_id)

  defp select_pass(query) do
    select(query, [row], %{
      id: row.provider_reservation_id,
      scheduled_contact_id: row.scheduled_contact_id,
      spacecraft_id: row.spacecraft_id,
      starts_at: row.starts_at,
      ends_at: row.ends_at,
      state: row.lifecycle_state
    })
  end

  @doc false
  def named_passes(org, mission, passes) do
    ids = Enum.map(passes, & &1.spacecraft_id)
    {:ok, spacecraft} = FleetDirectory.spacecraft_by_ids(org, mission, ids)

    Enum.map(passes, fn pass ->
      craft = spacecraft[pass.spacecraft_id]

      Map.put(pass, :spacecraft, %{
        id: pass.spacecraft_id,
        name: craft && craft.display_name,
        scid: craft && craft.scid
      })
    end)
  end
end
