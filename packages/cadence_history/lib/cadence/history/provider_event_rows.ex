defmodule Cadence.History.ProviderEventRows do
  @moduledoc """
  The provider's side of a booked pass: the events the provider sent about each reservation
  (`reservation.confirmed` when it was booked, `contact.completed` after the pass and, for a moved pass,
  `reservation.revised`), the inbox entry the product keeps for each (processed) and the inline
  evidence each entry points at.

  Everything hangs on the reservation ids and times of `Cadence.History.ContactRows` and on the change
  of `Cadence.History.ChangeRows`, so a revised event's evidence is the evidence its change names.
  """

  alias Cadence.History.{ContactRows, Context, Hash, Profile}

  @doc "Evidence and inbox rows of one pass."
  @spec rows(Profile.t(), Context.t(), map()) :: %{binary() => [map()]}
  def rows(%Profile{} = profile, %Context{} = ctx, pass) do
    ids = ContactRows.ids(profile, pass)
    booked_at = NaiveDateTime.add(pass.planned_aos, -2 * 86_400, :second)

    events =
      [
        event(
          profile,
          pass,
          :confirmed,
          "reservation.confirmed",
          1,
          NaiveDateTime.add(booked_at, 20, :second)
        ),
        event(
          profile,
          pass,
          :completed,
          "contact.completed",
          if(pass.moved, do: 2, else: 1),
          NaiveDateTime.add(pass.planned_los, 60, :second)
        )
      ] ++
        if pass.moved,
          do: [
            event(
              profile,
              pass,
              :revised,
              "reservation.revised",
              2,
              NaiveDateTime.add(pass.planned_aos, -3_600, :second)
            )
          ],
          else: []

    built = Enum.map(events, &build(profile, ctx, pass, ids, &1))

    %{
      "ground_network.provider_evidence" => Enum.map(built, & &1.evidence),
      "ground_network.provider_event_inbox" => Enum.map(built, & &1.inbox)
    }
  end

  defp event(_profile, _pass, key, type, revision, at),
    do: %{key: key, type: type, revision: revision, at: at}

  defp build(profile, ctx, pass, ids, event) do
    seed = profile.seed
    key = [pass.key, event.key]

    payload = %{
      "type" => event.type,
      "reservation_ref" => ids.reservation,
      "contact_ref" => Hash.id("contact", seed, [pass.key]),
      "revision" => event.revision,
      "occurred_at" => NaiveDateTime.to_iso8601(event.at) <> "Z"
    }

    sha =
      :crypto.hash(:sha256, :erlang.term_to_binary({seed, key}, [:deterministic]))
      |> Base.encode16(case: :lower)

    evidence_id = Hash.id("provider_evidence", seed, key)
    received = NaiveDateTime.add(event.at, 2, :second)
    processed = NaiveDateTime.add(received, 1, :second)

    %{
      evidence: %{
        provider_evidence_id: evidence_id,
        organization_id: ctx.organization_id,
        provider_account_id: ctx.provider_account_id,
        storage_kind: "inline",
        schema_type: "provider_event",
        media_type: "application/json",
        captured_at: received,
        byte_count: byte_size(Jason.encode!(payload)),
        content_sha256: sha,
        document: payload,
        external_object_ref: nil,
        metadata: %{"value" => %{"aged" => true}},
        inserted_at: received
      },
      inbox: %{
        provider_event_inbox_id: Hash.id("provider_event_inbox", seed, key),
        organization_id: ctx.organization_id,
        provider_account_id: ctx.provider_account_id,
        provider_account_version: ctx.provider_account_version,
        provider_event_cursor_id: nil,
        environment_ref: "production",
        channel_ref: "reservations",
        provider_event_id: Hash.id("provider_event", seed, key),
        schema_version: "1",
        event_type: event.type,
        sequence:
          NaiveDateTime.diff(event.at, ~N[2020-01-01 00:00:00]) * 4 +
            Hash.below(seed, [:seq | key], 4),
        resource_type: "reservation",
        resource_id: ids.reservation,
        resource_revision: event.revision,
        request_id: nil,
        correlation_id: ids.scheduled,
        client_reference: nil,
        provider_occurred_at: event.at,
        received_at: received,
        payload_document: %{"value" => payload},
        content_sha256: sha,
        provider_evidence_id: evidence_id,
        processing_state: "processed",
        attempt_count: 1,
        last_attempted_at: processed,
        processed_at: processed,
        error_document: %{"value" => %{}},
        identity_collision: false,
        mission_id: ctx.mission_id,
        provider_id: Enum.at(ctx.stations, pass.station)["provider_id"],
        provider_reservation_id: ids.reservation,
        scheduled_contact_id: ids.scheduled,
        contact_id: if(event.key == :completed and pass.outcome != :missed, do: ids.realized),
        inserted_at: received,
        updated_at: processed
      }
    }
  end
end
