defmodule Cadence.Contacts.Schedule.ContactChanges do
  @moduledoc """
  What a provider's change does to a scheduled contact, inside the caller's transaction: lock the
  contact, check it is not realized yet, move its window, append the revision. The decisions
  (which change, who may, the reservation's own steps) stay with Bookings; the contact's rows stay
  here. Rows are opaque to the caller: it gets them back from `lock/3`, `update_window/2` and
  `append_revision/5`, and reads them through `contact/1` and `revision/1`.
  """

  import Ecto.Query

  alias Cadence.Contacts.Schedule.ContactStore.ScheduledContactRow
  alias Cadence.Contacts.Schedule.ScheduledContactRevision
  alias Cadence.Contacts.Schedule.ScheduledContactRevisions
  alias Cadence.Contacts.Schedule.Store.ScheduledContactRevisionRow
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo

  @doc "The scheduled contact row, locked `FOR UPDATE`."
  def lock(organization_id, mission_id, scheduled_contact_id) do
    ScheduledContactRow
    |> where(
      [row],
      row.organization_id == ^organization_id and
        row.mission_id == ^mission_id and
        row.scheduled_contact_id == ^scheduled_contact_id
    )
    |> lock("FOR UPDATE")
    |> Repo.one()
    |> case do
      nil -> {:error, :scheduled_contact_not_found}
      row -> {:ok, row}
    end
  end

  @doc "`:ok` while the contact is still `scheduled` and unrealized."
  def require_pre_realization(%ScheduledContactRow{
        lifecycle_state: "scheduled",
        realized_contact_id: nil
      }),
      do: :ok

  def require_pre_realization(_row), do: {:error, :scheduled_contact_realization_started}

  @doc "The contact's domain value."
  def contact(%ScheduledContactRow{} = row), do: ScheduledContactRow.to_domain(row)

  @doc "The revision's domain value."
  def revision(%ScheduledContactRevisionRow{} = row),
    do: ScheduledContactRevisionRow.to_domain(row)

  @doc "Moves the contact to the window and provider facts of `change`'s after snapshot, as a new revision number."
  def update_window(row, change) do
    after_snapshot = JsonDocument.unwrap_value(change.after_snapshot_document)

    with {:ok, starts_at} <- datetime(after_snapshot["starts_at"], :starts_at),
         {:ok, ends_at} <- datetime(after_snapshot["ends_at"], :ends_at) do
      metadata =
        row.metadata
        |> JsonDocument.unwrap_value()
        |> Map.put("provider_execution", %{
          "ground_station_ref" => after_snapshot["ground_station_ref"],
          "antenna_or_service_pool_ref" => after_snapshot["antenna_or_service_pool_ref"],
          "estimated_capacity" => get_in(after_snapshot, ["extensions", "estimated_capacity"]),
          "cost" => get_in(after_snapshot, ["extensions", "cost"]),
          "provider_revision" => change.provider_revision
        })

      row
      |> ScheduledContactRow.revision_changeset(%{
        starts_at: starts_at,
        ends_at: ends_at,
        provider_contact_ref: after_snapshot["provider_contact_ref"],
        current_revision: row.current_revision + 1,
        metadata: JsonDocument.wrap_value(metadata)
      })
      |> Repo.update()
    end
  end

  def append_revision(contact_row, change, actor, now, reason \\ %{}) do
    contact = ScheduledContactRow.to_domain(contact_row)

    revision =
      ScheduledContactRevision.new(%{
        organization_id: contact.organization_id,
        mission_id: contact.mission_id,
        scheduled_contact_id: contact.scheduled_contact_id,
        revision: contact.current_revision,
        provider_reservation_change_id: change.provider_reservation_change_id,
        snapshot_document: ScheduledContactRevisions.snapshot(contact),
        reason_document:
          Map.merge(
            %{
              "kind" => "provider_change",
              "classification" => change.classification,
              "proposal_hash" => change.proposal_hash,
              "provider_revision" => change.provider_revision
            },
            reason
          ),
        created_by: actor["id"] || actor[:id] || "cadence",
        created_at: now
      })

    revision
    |> ScheduledContactRevisionRow.changeset()
    |> Repo.insert()
  end

  defp datetime(value, field) do
    case DateTime.from_iso8601(value || "") do
      {:ok, datetime, _offset} -> {:ok, datetime}
      _error -> {:error, {:provider_change_missing_or_invalid, field}}
    end
  end

  @doc """
  The uplink leg arrived late (`LateUplink`): the contact gains `ids`/`refs` and the command window
  as the next revision, with `reason_document` and `created_by`, in one transaction. `{:ok, :revised}`.
  """
  def revise_uplink(contact, {ids, refs, metadata}, reason_document, created_by, now) do
    Repo.transaction(fn ->
      row =
        Repo.get_by!(ScheduledContactRow,
          scheduled_contact_id: contact.scheduled_contact_id,
          mission_id: contact.mission_id
        )

      current = ScheduledContactRow.to_domain(row)

      revised =
        struct!(current,
          contact_intents: Enum.uniq(current.contact_intents ++ [:command_window]),
          path_template_ids: Enum.uniq(current.path_template_ids ++ ids),
          path_template_refs: Enum.uniq(current.path_template_refs ++ refs),
          metadata: Map.merge(current.metadata, metadata),
          current_revision: current.current_revision + 1
        )

      with {:ok, row} <-
             row |> ScheduledContactRow.uplink_revision_changeset(revised) |> Repo.update(),
           {:ok, _revision} <-
             insert_uplink_revision(
               ScheduledContactRow.to_domain(row),
               reason_document,
               created_by,
               now
             ) do
        :revised
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp insert_uplink_revision(contact, reason_document, created_by, now) do
    %{
      organization_id: contact.organization_id,
      mission_id: contact.mission_id,
      scheduled_contact_id: contact.scheduled_contact_id,
      revision: contact.current_revision,
      snapshot_document: ScheduledContactRevisions.snapshot(contact),
      reason_document: reason_document,
      created_by: created_by,
      created_at: now
    }
    |> ScheduledContactRevision.new()
    |> ScheduledContactRevisionRow.changeset()
    |> Repo.insert()
  end
end
