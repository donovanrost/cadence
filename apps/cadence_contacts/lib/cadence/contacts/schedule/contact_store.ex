defmodule Cadence.Contacts.Schedule.ContactStore do
  @moduledoc """
  Persists scheduled contacts, realized contacts, and their lifecycle actions.
  """

  import Ecto.Query

  alias Ecto.Changeset
  alias Ecto.Multi

  alias Cadence.Contacts.Schedule.ContactStore.ContactActionRow
  alias Cadence.Contacts.Schedule.ContactStore.RealizedContactRow
  alias Cadence.Contacts.Schedule.ContactStore.ScheduledContactRow
  alias Cadence.Contacts.Schedule.Contracts.ContactAction
  alias Cadence.Contacts.Schedule.Contracts.Facts
  alias Cadence.Contacts.Schedule.Contracts.OperationalEvents, as: ContactEvents
  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.Contacts.Schedule.Contracts.ScheduledContact
  alias Cadence.Contacts.Schedule.OpenContacts
  alias Cadence.Contacts.Schedule.ScheduledContactRevisions
  alias Cadence.Contacts.Schedule.Scheduler
  alias Cadence.Contacts.Schedule.SchedulerReadModel
  alias Cadence.Contacts.Schedule.Validation
  alias Cadence.Platform.Audited
  alias Cadence.Platform.BulkLookup
  alias Cadence.Platform.EventBus
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.Repo

  @spec persist_scheduled(ScheduledContact.t()) ::
          {:ok, ScheduledContact.t()} | {:error, term()}
  def persist_scheduled(%ScheduledContact{} = scheduled_contact) do
    persist_scheduled(EventBus, scheduled_contact)
  end

  @spec persist_scheduled(EventBus.server(), ScheduledContact.t()) ::
          {:ok, ScheduledContact.t()} | {:error, term()}
  def persist_scheduled(event_bus, %ScheduledContact{} = scheduled_contact) do
    Multi.new()
    |> Multi.insert(
      :scheduled_contact,
      ScheduledContactRow.changeset(scheduled_contact),
      on_conflict: :nothing,
      conflict_target: [:mission_id, :scheduled_contact_id]
    )
    |> Multi.run(:operational_event, fn repo, %{scheduled_contact: row} ->
      row
      |> ScheduledContactRow.to_domain()
      |> persist_contact_operational_event(repo)
    end)
    |> Multi.run(:scheduled_contact_revision, fn repo, %{scheduled_contact: row} ->
      ScheduledContactRevisions.ensure_initial(repo, ScheduledContactRow.to_domain(row))
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{scheduled_contact: %ScheduledContactRow{} = row}} ->
        row
        |> ScheduledContactRow.to_domain()
        |> then(&notify_contact_changed(event_bus, &1))

      {:error, _operation, %Changeset{} = changeset, _changes_so_far} ->
        {:error, changeset}

      {:error, _operation, reason, _changes_so_far} ->
        {:error, reason}
    end
  end

  @spec fetch_scheduled(binary(), binary()) ::
          {:ok, ScheduledContact.t()} | {:error, term()}
  def fetch_scheduled(mission_id, scheduled_contact_id)
      when is_binary(mission_id) and is_binary(scheduled_contact_id) do
    case Repo.get_by(ScheduledContactRow,
           mission_id: mission_id,
           scheduled_contact_id: scheduled_contact_id
         ) do
      nil -> {:error, :scheduled_contact_not_found}
      %ScheduledContactRow{} = row -> {:ok, ScheduledContactRow.to_domain(row)}
    end
  end

  @spec fetch_scheduled(binary(), binary(), binary()) ::
          {:ok, ScheduledContact.t()} | {:error, term()}
  def fetch_scheduled(organization_id, mission_id, scheduled_contact_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(scheduled_contact_id) do
    case Repo.get_by(ScheduledContactRow,
           organization_id: organization_id,
           mission_id: mission_id,
           scheduled_contact_id: scheduled_contact_id
         ) do
      nil -> {:error, :scheduled_contact_not_found}
      %ScheduledContactRow{} = row -> {:ok, ScheduledContactRow.to_domain(row)}
    end
  end

  @spec fetch_scheduled_by_provider_ref(binary(), binary()) ::
          {:ok, ScheduledContact.t()} | {:error, :scheduled_contact_not_found}
  def fetch_scheduled_by_provider_ref(mission_id, provider_contact_ref)
      when is_binary(mission_id) and is_binary(provider_contact_ref) do
    case Repo.get_by(ScheduledContactRow,
           mission_id: mission_id,
           provider_contact_ref: provider_contact_ref
         ) do
      nil -> {:error, :scheduled_contact_not_found}
      %ScheduledContactRow{} = row -> {:ok, ScheduledContactRow.to_domain(row)}
    end
  end

  @spec list_scheduled(binary()) :: [ScheduledContact.t()]
  def list_scheduled(mission_id) when is_binary(mission_id) do
    ScheduledContactRow
    |> where([row], row.mission_id == ^mission_id)
    |> order_by([row], asc: row.starts_at, asc: row.scheduled_contact_id)
    |> Repo.all()
    |> Enum.map(&ScheduledContactRow.to_domain/1)
  end

  @spec list_scheduled(binary(), binary()) :: [ScheduledContact.t()]
  def list_scheduled(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    ScheduledContactRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> order_by([row], asc: row.starts_at, asc: row.scheduled_contact_id)
    |> Repo.all()
    |> Enum.map(&ScheduledContactRow.to_domain/1)
  end

  @spec list_actions(binary(), keyword()) :: [ContactAction.t()]
  def list_actions(mission_id, opts) when is_binary(mission_id) and is_list(opts) do
    ContactActionRow
    |> where([row], row.mission_id == ^mission_id)
    |> maybe_filter_contact_actions(opts)
    |> order_by([row], asc: row.occurred_at, asc: row.contact_action_id)
    |> Repo.all()
    |> Enum.map(&ContactActionRow.to_domain/1)
  end

  @spec list_actions(binary(), binary(), keyword()) :: [ContactAction.t()]
  def list_actions(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    ContactActionRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> maybe_filter_contact_actions(opts)
    |> order_by([row], asc: row.occurred_at, asc: row.contact_action_id)
    |> Repo.all()
    |> Enum.map(&ContactActionRow.to_domain/1)
  end

  @doc """
  The contact actions of `mission_ids` from `since` on (all without it), oldest first within a
  mission: one statement whatever the number of missions.
  """
  @spec list_actions_many(binary(), [binary()], DateTime.t() | nil) :: [ContactAction.t()]
  def list_actions_many(_organization_id, [], _since), do: []

  def list_actions_many(organization_id, mission_ids, since) do
    ContactActionRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id in ^mission_ids
    )
    |> then(fn query ->
      if since, do: where(query, [row], row.occurred_at >= ^since), else: query
    end)
    |> order_by([row], asc: row.occurred_at, asc: row.contact_action_id)
    |> Repo.all()
    |> Enum.map(&ContactActionRow.to_domain/1)
  end

  @spec persist_realized(RealizedContact.t()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def persist_realized(%RealizedContact{} = realized_contact) do
    persist_realized(EventBus, realized_contact)
  end

  @spec persist_realized(EventBus.server(), RealizedContact.t()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def persist_realized(event_bus, %RealizedContact{} = realized_contact) do
    with :ok <- Validation.realized_contact(realized_contact) do
      Multi.new()
      |> Multi.insert(:realized_contact, RealizedContactRow.changeset(realized_contact),
        on_conflict: :nothing,
        conflict_target: [:mission_id, :realized_contact_id]
      )
      |> Multi.run(:operational_event, fn repo, %{realized_contact: row} ->
        row
        |> RealizedContactRow.to_domain()
        |> persist_contact_operational_event(repo)
      end)
      |> Repo.transaction()
      |> case do
        {:ok, %{realized_contact: %RealizedContactRow{} = row}} ->
          row
          |> RealizedContactRow.to_domain()
          |> then(&notify_contact_changed(event_bus, &1))

        {:error, _operation, %Changeset{} = changeset, _changes_so_far} ->
          {:error, changeset}

        {:error, _operation, reason, _changes_so_far} ->
          {:error, reason}
      end
    end
  end

  @spec fetch_realized(binary(), binary()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def fetch_realized(mission_id, realized_contact_id)
      when is_binary(mission_id) and is_binary(realized_contact_id) do
    case Repo.get_by(RealizedContactRow,
           mission_id: mission_id,
           realized_contact_id: realized_contact_id
         ) do
      nil -> {:error, :realized_contact_not_found}
      %RealizedContactRow{} = row -> {:ok, RealizedContactRow.to_domain(row)}
    end
  end

  @spec fetch_realized(binary(), binary(), binary()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def fetch_realized(organization_id, mission_id, realized_contact_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(realized_contact_id) do
    case Repo.get_by(RealizedContactRow,
           organization_id: organization_id,
           mission_id: mission_id,
           realized_contact_id: realized_contact_id
         ) do
      nil -> {:error, :realized_contact_not_found}
      %RealizedContactRow{} = row -> {:ok, RealizedContactRow.to_domain(row)}
    end
  end

  @doc "Realized contacts of a mission by id in one query: `%{realized_contact_id => contact}`."
  @spec fetch_realized_many(binary(), binary(), [binary()]) :: %{binary() => RealizedContact.t()}
  def fetch_realized_many(_organization_id, _mission_id, []), do: %{}

  def fetch_realized_many(organization_id, mission_id, ids) when is_list(ids) do
    ids
    |> Enum.uniq()
    |> Enum.chunk_every(500)
    |> Enum.flat_map(fn chunk ->
      RealizedContactRow
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.realized_contact_id in ^chunk
      )
      |> Repo.all()
    end)
    |> Map.new(&{&1.realized_contact_id, RealizedContactRow.to_domain(&1)})
  end

  @doc """
  The realized contacts with one of `ids` in one of `mission_ids`, keyed by `{mission_id,
  realized_contact_id}`: one statement per 500 ids whatever the number of missions.
  """
  @spec fetch_realized_in(binary(), [binary()], [binary()]) :: %{
          {binary(), binary()} => RealizedContact.t()
        }
  def fetch_realized_in(_organization_id, [], _ids), do: %{}
  def fetch_realized_in(_organization_id, _mission_ids, []), do: %{}

  def fetch_realized_in(organization_id, mission_ids, ids) do
    ids
    |> Enum.uniq()
    |> Enum.chunk_every(500)
    |> Enum.flat_map(fn chunk ->
      RealizedContactRow
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id in ^mission_ids and
          row.realized_contact_id in ^chunk
      )
      |> Repo.all()
    end)
    |> Map.new(&{{&1.mission_id, &1.realized_contact_id}, RealizedContactRow.to_domain(&1)})
  end

  @doc """
  The mission's realized contacts that could carry a release: booked (they have a scheduled
  contact) and `defined` or `active`, in one query.
  """
  @spec list_release_candidates(binary(), binary()) :: [RealizedContact.t()]
  def list_release_candidates(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    RealizedContactRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.lifecycle_state in ^Enum.map(OpenContacts.states(), &Atom.to_string/1) and
        not is_nil(row.scheduled_contact_id)
    )
    |> order_by([row], asc: row.realized_at, asc: row.realized_contact_id)
    |> Repo.all()
    |> Enum.map(&RealizedContactRow.to_domain/1)
  end

  @doc "Scheduled contacts of a mission by id in bounded batches: `%{scheduled_contact_id => contact}`."
  @spec fetch_scheduled_many(binary(), binary(), [binary()]) :: %{
          binary() => ScheduledContact.t()
        }
  def fetch_scheduled_many(_organization_id, _mission_id, []), do: %{}

  def fetch_scheduled_many(organization_id, mission_id, ids) when is_list(ids) do
    ScheduledContactRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> BulkLookup.by_id(:scheduled_contact_id, ids)
    |> Map.new(&{&1.scheduled_contact_id, ScheduledContactRow.to_domain(&1)})
  end

  @spec list_realized(binary()) :: [RealizedContact.t()]
  def list_realized(mission_id) when is_binary(mission_id) do
    RealizedContactRow
    |> where([row], row.mission_id == ^mission_id)
    |> order_by([row], asc: row.realized_at, asc: row.realized_contact_id)
    |> Repo.all()
    |> Enum.map(&RealizedContactRow.to_domain/1)
  end

  @spec list_realized(binary(), binary()) :: [RealizedContact.t()]
  def list_realized(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    RealizedContactRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> order_by([row], asc: row.realized_at, asc: row.realized_contact_id)
    |> Repo.all()
    |> Enum.map(&RealizedContactRow.to_domain/1)
  end

  @spec persist_action(ContactAction.t()) :: {:ok, ContactAction.t()} | {:error, term()}
  def persist_action(%ContactAction{} = contact_action) do
    persist_action(EventBus, contact_action)
  end

  @spec persist_action(EventBus.server(), ContactAction.t()) ::
          {:ok, ContactAction.t()} | {:error, term()}
  def persist_action(event_bus, %ContactAction{} = contact_action) do
    with {:ok, stored} <- persist_action_unpublished(contact_action) do
      Facts.publish(event_bus, stored)
      audited(stored)
      {:ok, stored}
    end
  end

  @doc "Persists the action in a caller's transaction for publication after commit."
  def persist_action_unpublished(%ContactAction{} = contact_action) do
    Multi.new()
    |> Multi.insert(
      :contact_action,
      ContactActionRow.changeset(contact_action),
      on_conflict: :nothing,
      conflict_target: [:mission_id, :contact_action_id]
    )
    |> Multi.run(:contact_action_operational_event, fn repo, %{contact_action: row} ->
      row
      |> ContactActionRow.to_domain()
      |> ContactEvents.from_contact_action()
      |> then(&OperationalEvents.persist_event(repo, &1))
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{contact_action: %ContactActionRow{} = row}} ->
        {:ok, ContactActionRow.to_domain(row)}

      {:error, _operation, %Changeset{} = changeset, _changes_so_far} ->
        {:error, changeset}

      {:error, _operation, reason, _changes_so_far} ->
        {:error, reason}
    end
  end

  @doc "Publishes a committed action persisted with `persist_action_unpublished/1`."
  def publish_action(%ContactAction{} = contact_action) do
    audited(contact_action)
    Facts.publish(EventBus, contact_action)
  end

  # A contact action is an audited record (`contacts`): tell the organization audit.
  defp audited(%ContactAction{organization_id: organization_id, mission_id: mission_id})
       when is_binary(organization_id),
       do: Audited.publish(organization_id, "contacts", mission_id)

  defp audited(%ContactAction{}), do: :ok

  @spec persist_realization(ScheduledContact.t(), RealizedContact.t()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def persist_realization(
        %ScheduledContact{} = scheduled_contact,
        %RealizedContact{} = realized_contact
      ) do
    Multi.new()
    |> Multi.insert(:realized_contact, RealizedContactRow.changeset(realized_contact))
    |> Multi.run(:scheduled_contact, fn repo, _changes ->
      case repo.get_by(ScheduledContactRow,
             mission_id: scheduled_contact.mission_id,
             scheduled_contact_id: scheduled_contact.scheduled_contact_id
           ) do
        nil ->
          {:error, :scheduled_contact_not_found}

        %ScheduledContactRow{} = row ->
          row
          |> ScheduledContactRow.realized_changeset(scheduled_contact, realized_contact)
          |> repo.update()
      end
    end)
    |> Multi.run(:realized_contact_operational_event, fn repo, %{realized_contact: row} ->
      row
      |> RealizedContactRow.to_domain()
      |> persist_contact_operational_event(repo)
    end)
    |> Multi.run(:scheduled_contact_operational_event, fn repo, %{scheduled_contact: row} ->
      row
      |> ScheduledContactRow.to_domain()
      |> persist_contact_operational_event(repo)
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{realized_contact: %RealizedContactRow{} = row}} ->
        {:ok, RealizedContactRow.to_domain(row)}

      {:error, _operation, %Changeset{} = changeset, _changes_so_far} ->
        {:error, changeset}

      {:error, _operation, reason, _changes_so_far} ->
        {:error, reason}
    end
  end

  @spec update_scheduled_lifecycle(ScheduledContact.t(), atom(), map()) ::
          {:ok, ScheduledContact.t()} | {:error, term()}
  def update_scheduled_lifecycle(
        %ScheduledContact{} = scheduled_contact,
        lifecycle_state,
        metadata_patch
      )
      when is_atom(lifecycle_state) and is_map(metadata_patch) do
    case Repo.get_by(ScheduledContactRow,
           mission_id: scheduled_contact.mission_id,
           scheduled_contact_id: scheduled_contact.scheduled_contact_id
         ) do
      nil ->
        {:error, :scheduled_contact_not_found}

      %ScheduledContactRow{} = row ->
        Multi.new()
        |> Multi.update(
          :scheduled_contact,
          ScheduledContactRow.lifecycle_changeset(row, lifecycle_state, metadata_patch)
        )
        |> Multi.run(:operational_event, fn repo, %{scheduled_contact: updated_row} ->
          updated_row
          |> ScheduledContactRow.to_domain()
          |> persist_contact_operational_event(repo)
        end)
        |> Repo.transaction()
        |> case do
          {:ok, %{scheduled_contact: %ScheduledContactRow{} = updated_row}} ->
            {:ok, ScheduledContactRow.to_domain(updated_row)}

          {:error, _operation, %Changeset{} = changeset, _changes_so_far} ->
            {:error, changeset}

          {:error, _operation, reason, _changes_so_far} ->
            {:error, reason}
        end
    end
  end

  @spec update_realized_lifecycle(RealizedContact.t(), atom(), map()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def update_realized_lifecycle(
        %RealizedContact{} = realized_contact,
        lifecycle_state,
        metadata_patch
      )
      when is_atom(lifecycle_state) and is_map(metadata_patch) do
    case Repo.get_by(RealizedContactRow,
           mission_id: realized_contact.mission_id,
           realized_contact_id: realized_contact.realized_contact_id
         ) do
      nil ->
        {:error, :realized_contact_not_found}

      %RealizedContactRow{} = row ->
        Multi.new()
        |> Multi.update(
          :realized_contact,
          RealizedContactRow.lifecycle_changeset(row, lifecycle_state, metadata_patch)
        )
        |> Multi.run(:operational_event, fn repo, %{realized_contact: updated_row} ->
          updated_row
          |> RealizedContactRow.to_domain()
          |> persist_contact_operational_event(repo)
        end)
        |> Repo.transaction()
        |> case do
          {:ok, %{realized_contact: %RealizedContactRow{} = updated_row}} ->
            {:ok, RealizedContactRow.to_domain(updated_row)}

          {:error, _operation, %Changeset{} = changeset, _changes_so_far} ->
            {:error, changeset}

          {:error, _operation, reason, _changes_so_far} ->
            {:error, reason}
        end
    end
  end

  @doc """
  Scheduled contacts' runs that were realized but never started, inside their window (ux U45):
  the runtime start failed, e.g. the station listener was still held by the previous pass.
  """
  @spec defined_realized_to_start(DateTime.t(), binary() | nil) :: [RealizedContact.t()]
  def defined_realized_to_start(%DateTime{} = reference_time, mission_id) do
    RealizedContactRow
    |> join(
      :inner,
      [realized_contact_row],
      scheduled_contact_row in ScheduledContactRow,
      on:
        realized_contact_row.mission_id == scheduled_contact_row.mission_id and
          realized_contact_row.scheduled_contact_id == scheduled_contact_row.scheduled_contact_id
    )
    |> where(
      [realized_contact_row, scheduled_contact_row],
      realized_contact_row.lifecycle_state == "defined" and
        scheduled_contact_row.starts_at <= ^reference_time and
        (is_nil(scheduled_contact_row.ends_at) or scheduled_contact_row.ends_at > ^reference_time)
    )
    |> maybe_filter_joined_realized_contacts_by_mission(mission_id)
    |> order_by([realized_contact_row, _scheduled_contact_row],
      asc: realized_contact_row.realized_at,
      asc: realized_contact_row.realized_contact_id
    )
    |> select([realized_contact_row, _scheduled_contact_row], realized_contact_row)
    |> Repo.all()
    |> Enum.map(&RealizedContactRow.to_domain/1)
  end

  @doc """
  Realized contacts still `defined` that will never start (the orphan sweep): a scheduled one
  whose window ended before `window_ended_before`, and an unscheduled (hand-started) one realized
  before `realized_before`. `[{contact, reason}]`, reason "window_ended" or "never_started".
  """
  @spec never_started(DateTime.t(), DateTime.t(), binary() | nil) :: [
          {RealizedContact.t(), binary()}
        ]
  def never_started(%DateTime{} = window_ended_before, %DateTime{} = realized_before, mission_id) do
    scheduled =
      RealizedContactRow
      |> join(:inner, [r], s in ScheduledContactRow,
        on: r.mission_id == s.mission_id and r.scheduled_contact_id == s.scheduled_contact_id
      )
      |> where(
        [r, s],
        r.lifecycle_state == "defined" and not is_nil(s.ends_at) and
          s.ends_at < ^window_ended_before
      )
      |> maybe_filter_joined_realized_contacts_by_mission(mission_id)
      |> select([r, _s], r)
      |> Repo.all()
      |> Enum.map(&{RealizedContactRow.to_domain(&1), "window_ended"})

    unscheduled =
      RealizedContactRow
      |> where(
        [r],
        r.lifecycle_state == "defined" and is_nil(r.scheduled_contact_id) and
          r.realized_at < ^realized_before
      )
      |> then(fn query ->
        if mission_id, do: where(query, [r], r.mission_id == ^mission_id), else: query
      end)
      |> Repo.all()
      |> Enum.map(&{RealizedContactRow.to_domain(&1), "never_started"})

    Enum.sort_by(scheduled ++ unscheduled, fn {contact, _reason} ->
      contact.realized_contact_id
    end)
  end

  @spec due_scheduled(DateTime.t(), binary() | nil) :: [ScheduledContact.t()]
  def due_scheduled(%DateTime{} = reference_time, mission_id) do
    ScheduledContactRow
    |> where(
      [row],
      row.lifecycle_state == "scheduled" and row.starts_at <= ^reference_time and
        (is_nil(row.ends_at) or row.ends_at > ^reference_time)
    )
    |> maybe_filter_scheduled_contacts_by_mission(mission_id)
    |> order_by([row], asc: row.starts_at, asc: row.scheduled_contact_id)
    |> Repo.all()
    |> Enum.map(&ScheduledContactRow.to_domain/1)
  end

  @spec expired_scheduled(DateTime.t(), binary() | nil) :: [ScheduledContact.t()]
  def expired_scheduled(%DateTime{} = reference_time, mission_id) do
    ScheduledContactRow
    |> where(
      [row],
      row.lifecycle_state == "scheduled" and not is_nil(row.ends_at) and
        row.ends_at <= ^reference_time
    )
    |> maybe_filter_scheduled_contacts_by_mission(mission_id)
    |> order_by([row], asc: row.ends_at, asc: row.scheduled_contact_id)
    |> Repo.all()
    |> Enum.map(&ScheduledContactRow.to_domain/1)
  end

  @spec completed_scheduled(DateTime.t(), binary() | nil) :: [ScheduledContact.t()]
  def completed_scheduled(%DateTime{} = reference_time, mission_id) do
    ScheduledContactRow
    |> where(
      [row],
      row.lifecycle_state == "realized" and not is_nil(row.ends_at) and
        row.ends_at <= ^reference_time
    )
    |> maybe_filter_scheduled_contacts_by_mission(mission_id)
    |> order_by([row], asc: row.ends_at, asc: row.scheduled_contact_id)
    |> Repo.all()
    |> Enum.map(&ScheduledContactRow.to_domain/1)
  end

  @spec active_realized_to_restart(DateTime.t(), binary() | nil) :: [RealizedContact.t()]
  def active_realized_to_restart(%DateTime{} = reference_time, mission_id) do
    RealizedContactRow
    |> join(
      :left,
      [realized_contact_row],
      scheduled_contact_row in ScheduledContactRow,
      on:
        realized_contact_row.mission_id == scheduled_contact_row.mission_id and
          realized_contact_row.scheduled_contact_id == scheduled_contact_row.scheduled_contact_id
    )
    |> where(
      [realized_contact_row, scheduled_contact_row],
      realized_contact_row.lifecycle_state == "active" and
        (is_nil(scheduled_contact_row.scheduled_contact_id) or
           is_nil(scheduled_contact_row.ends_at) or
           scheduled_contact_row.ends_at > ^reference_time)
    )
    |> maybe_filter_joined_realized_contacts_by_mission(mission_id)
    |> order_by([realized_contact_row, _scheduled_contact_row],
      asc: realized_contact_row.realized_at,
      asc: realized_contact_row.realized_contact_id
    )
    |> select([realized_contact_row, _scheduled_contact_row], realized_contact_row)
    |> Repo.all()
    |> Enum.map(&RealizedContactRow.to_domain/1)
  end

  @spec expired_active_realized(DateTime.t(), binary() | nil) :: [RealizedContact.t()]
  def expired_active_realized(%DateTime{} = reference_time, mission_id) do
    RealizedContactRow
    |> join(
      :inner,
      [realized_contact_row],
      scheduled_contact_row in ScheduledContactRow,
      on:
        realized_contact_row.mission_id == scheduled_contact_row.mission_id and
          realized_contact_row.scheduled_contact_id == scheduled_contact_row.scheduled_contact_id
    )
    |> where(
      [realized_contact_row, scheduled_contact_row],
      realized_contact_row.lifecycle_state == "active" and
        not is_nil(scheduled_contact_row.ends_at) and
        scheduled_contact_row.ends_at <= ^reference_time
    )
    |> maybe_filter_joined_realized_contacts_by_mission(mission_id)
    |> order_by(
      [realized_contact_row, scheduled_contact_row],
      asc: scheduled_contact_row.ends_at,
      asc: realized_contact_row.realized_contact_id
    )
    |> select([realized_contact_row, _scheduled_contact_row], realized_contact_row)
    |> Repo.all()
    |> Enum.map(&RealizedContactRow.to_domain/1)
  end

  @spec scheduler_wakeups(DateTime.t(), binary() | nil) :: [
          %{mission_id: binary(), wake_at: DateTime.t()}
        ]
  def scheduler_wakeups(%DateTime{} = reference_time, mission_id) do
    scheduled_contacts =
      ScheduledContactRow
      |> where([row], row.lifecycle_state in ["scheduled", "realized"])
      |> maybe_filter_scheduled_contacts_by_mission(mission_id)
      |> Repo.all()
      |> Enum.map(&ScheduledContactRow.to_domain/1)

    active_realized_wakeups =
      RealizedContactRow
      |> join(
        :inner,
        [realized_contact_row],
        scheduled_contact_row in ScheduledContactRow,
        on:
          realized_contact_row.mission_id == scheduled_contact_row.mission_id and
            realized_contact_row.scheduled_contact_id ==
              scheduled_contact_row.scheduled_contact_id
      )
      |> where(
        [realized_contact_row, scheduled_contact_row],
        realized_contact_row.lifecycle_state == "active" and
          not is_nil(scheduled_contact_row.ends_at)
      )
      |> maybe_filter_joined_realized_contacts_by_mission(mission_id)
      |> select([realized_contact_row, scheduled_contact_row], %{
        mission_id: realized_contact_row.mission_id,
        wake_at: scheduled_contact_row.ends_at
      })
      |> Repo.all()

    SchedulerReadModel.wakeups(scheduled_contacts, active_realized_wakeups, reference_time)
  end

  @spec scheduler_projection(binary()) :: %{
          scheduled_contacts: %{optional(binary()) => ScheduledContact.t()}
        }
  def scheduler_projection(mission_id) when is_binary(mission_id) do
    ScheduledContactRow
    |> where(
      [row],
      row.mission_id == ^mission_id and row.lifecycle_state in ["scheduled", "realized"]
    )
    |> Repo.all()
    |> Enum.map(&ScheduledContactRow.to_domain/1)
    |> SchedulerReadModel.projection()
  end

  @spec notify_contact_changed(ScheduledContact.t() | RealizedContact.t()) ::
          {:ok, ScheduledContact.t() | RealizedContact.t()}
  def notify_contact_changed(%ScheduledContact{} = scheduled_contact) do
    notify_contact_changed(EventBus, scheduled_contact)
  end

  def notify_contact_changed(%RealizedContact{} = realized_contact) do
    notify_contact_changed(EventBus, realized_contact)
  end

  @spec notify_contact_changed(
          EventBus.server(),
          ScheduledContact.t() | RealizedContact.t()
        ) :: {:ok, ScheduledContact.t() | RealizedContact.t()}
  def notify_contact_changed(event_bus, %ScheduledContact{} = scheduled_contact) do
    Scheduler.notify_contact_changed(scheduled_contact)
    Facts.publish(event_bus, scheduled_contact)
    {:ok, scheduled_contact}
  end

  def notify_contact_changed(event_bus, %RealizedContact{} = realized_contact) do
    Scheduler.notify_contact_changed(realized_contact)
    Facts.publish(event_bus, realized_contact)
    {:ok, realized_contact}
  end

  @doc """
  Ended contacts a settler should have and may not (reconcile's sweep): `settling` ones (a node
  restart loses their settler), and ones ended before #71 whose runtime is still among
  `running_ids`. `mission_id` nil sweeps every mission's `settling` contacts.
  """
  @spec list_settling_candidates(binary() | nil, [binary()]) :: [RealizedContact.t()]
  def list_settling_candidates(mission_id, running_ids) do
    settling = Repo.all(settling_query(mission_id))

    legacy =
      case running_ids do
        [] -> []
        ids -> Repo.all(ended_before_settlement_query(mission_id, ids))
      end

    (settling ++ legacy)
    |> Enum.uniq_by(& &1.realized_contact_id)
    |> Enum.sort_by(& &1.realized_contact_id)
    |> Enum.map(&RealizedContactRow.to_domain/1)
  end

  @doc """
  The query for the ended contacts whose settlement is `settling` (one mission's, or every
  mission's for nil). It is answered by `realized_contacts_to_settle_idx`, which holds only the
  contacts still to settle, so its cost does not grow with the settled history.
  """
  @spec settling_query(binary() | nil) :: Ecto.Query.t()
  def settling_query(mission_id) do
    from(row in RealizedContactRow,
      where:
        row.lifecycle_state in ["stopped", "completed"] and
          fragment("(? -> 'value' -> 'settlement' ->> 'state') = 'settling'", row.metadata)
    )
    |> filter_realized_mission(mission_id)
  end

  # Ended before #71 (no settlement document) with a runtime still among `ids`: by primary key.
  defp ended_before_settlement_query(mission_id, ids) do
    from(row in RealizedContactRow,
      where:
        row.realized_contact_id in ^ids and row.lifecycle_state in ["stopped", "completed"] and
          fragment("? -> 'value' -> 'settlement' IS NULL", row.metadata)
    )
    |> filter_realized_mission(mission_id)
  end

  @doc "A mission's contacts whose settlement is `unsettled`, by id."
  @spec list_unsettled(binary()) :: [RealizedContact.t()]
  def list_unsettled(mission_id) do
    mission_id
    |> unsettled_query()
    |> Repo.all()
    |> Enum.map(&RealizedContactRow.to_domain/1)
  end

  @doc "The query for a mission's `unsettled` contacts; answered by `realized_contacts_unsettled_idx`."
  @spec unsettled_query(binary()) :: Ecto.Query.t()
  def unsettled_query(mission_id) do
    from(row in RealizedContactRow,
      where:
        row.mission_id == ^mission_id and
          fragment("(? -> 'value' -> 'settlement' ->> 'state') = 'unsettled'", row.metadata),
      order_by: [asc: row.realized_contact_id]
    )
  end

  @doc "A mission's ended contacts among `ids` whose settlement was never inspected, by id."
  @spec list_uninspected(binary(), [binary()]) :: [RealizedContact.t()]
  def list_uninspected(_mission_id, []), do: []

  def list_uninspected(mission_id, ids) do
    from(row in RealizedContactRow,
      where:
        row.mission_id == ^mission_id and row.realized_contact_id in ^ids and
          row.lifecycle_state in ["stopped", "completed"] and
          (fragment("? -> 'value' -> 'settlement' IS NULL", row.metadata) or
             fragment("? -> 'value' -> 'settlement' ->> 'state' = 'inspecting'", row.metadata) or
             (fragment("? -> 'value' -> 'settlement' ->> 'runtime' = 'absent'", row.metadata) and
                fragment("? -> 'value' -> 'settlement' -> 'inspected_at' IS NULL", row.metadata))),
      order_by: [asc: row.realized_contact_id]
    )
    |> Repo.all()
    |> Enum.map(&RealizedContactRow.to_domain/1)
  end

  @doc """
  The active realized contact of a reservation's scheduled contact, as a subquery for the caller's
  `exists/1`: the reservation is the caller's `parent_as(:reservation)` binding (one statement).
  """
  @spec active_realized_for_reservation() :: Ecto.Query.t()
  def active_realized_for_reservation do
    from(contact in RealizedContactRow,
      where:
        contact.organization_id == parent_as(:reservation).organization_id and
          contact.mission_id == parent_as(:reservation).mission_id and
          contact.scheduled_contact_id == parent_as(:reservation).scheduled_contact_id and
          contact.lifecycle_state == "active"
    )
  end

  defp filter_realized_mission(query, nil), do: query

  defp filter_realized_mission(query, mission_id),
    do: where(query, [row], row.mission_id == ^mission_id)

  defp persist_contact_operational_event(%ScheduledContact{} = scheduled_contact, repo) do
    scheduled_contact
    |> ContactEvents.from_scheduled_contact_interval()
    |> then(&OperationalEvents.persist_event(repo, &1))
  end

  defp persist_contact_operational_event(%RealizedContact{} = realized_contact, repo) do
    realized_contact
    |> ContactEvents.from_realized_contact_interval()
    |> then(&OperationalEvents.persist_event(repo, &1))
  end

  defp maybe_filter_contact_actions(query, opts) do
    query
    |> maybe_filter_contact_actions_by_scheduled_contact(opts)
    |> maybe_filter_contact_actions_by_realized_contact(opts)
  end

  defp maybe_filter_contact_actions_by_scheduled_contact(query, opts) do
    case Keyword.get(opts, :scheduled_contact_id) do
      nil ->
        query

      scheduled_contact_id ->
        where(query, [row], row.scheduled_contact_id == ^scheduled_contact_id)
    end
  end

  defp maybe_filter_contact_actions_by_realized_contact(query, opts) do
    case Keyword.get(opts, :realized_contact_id) do
      nil -> query
      realized_contact_id -> where(query, [row], row.realized_contact_id == ^realized_contact_id)
    end
  end

  defp maybe_filter_scheduled_contacts_by_mission(query, nil), do: query

  defp maybe_filter_scheduled_contacts_by_mission(query, mission_id) when is_binary(mission_id) do
    where(query, [row], row.mission_id == ^mission_id)
  end

  defp maybe_filter_joined_realized_contacts_by_mission(query, nil), do: query

  defp maybe_filter_joined_realized_contacts_by_mission(query, mission_id)
       when is_binary(mission_id) do
    where(
      query,
      [realized_contact_row, _scheduled_contact_row],
      realized_contact_row.mission_id == ^mission_id
    )
  end
end
