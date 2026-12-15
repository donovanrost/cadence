defmodule CadenceWeb.Console.AttentionController do
  @moduledoc """
  Acknowledge and resolve a mission attention item (DECISIONS #54, ux U32).
  Contract: docs/apogee/api/contacts.md. The actor is always the signed-in user
  (DECISIONS #30/#32): a body naming an actor gets `actor_not_assignable`.
  """

  use CadenceWeb, :controller

  alias Cadence.Platform.Attention
  alias Cadence.Platform.Attention.Contracts.Query
  alias Cadence.Reads.AttentionIssue
  alias Cadence.Reads.ContactSettlementAttention
  alias CadenceWeb.Console.Problem

  @max_action_text 200
  @actor_keys ~w(actor actor_id actor_kind user_id resolved_by acknowledged_by by)

  @doc """
  `GET …/attention/contact_settlement?reservation_id=` (U37, #847): the open settlement item for
  one pass's booking, or `data: null`. The Contacts drawer reads this instead of the whole action
  queue.
  """
  def settlement(conn, %{"reservation_id" => reservation_id})
      when is_binary(reservation_id) and reservation_id != "" do
    query = query(conn)

    item =
      ContactSettlementAttention.for_reservation(
        query.organization_id,
        query.mission_id,
        reservation_id
      )

    data =
      item &&
        ContactSettlementAttention |> AttentionIssue.present(item, query) |> wire()

    json(conn, %{data: data})
  end

  def settlement(conn, _params),
    do: problem(conn, {:invalid_params, %{"reservation_id" => "is required"}})

  # todo(authz): Cedar should decide who may acknowledge or resolve each attention source (any
  # mission operator today), e.g. only provider-account owners for pass resolutions.
  def acknowledge(conn, %{"source" => source, "id" => id} = params) do
    with :ok <- no_actor(params),
         {:ok, source} <- source(source) do
      respond(conn, Attention.act(:acknowledge, scope(conn), mission_id(conn), source, id, %{}))
    else
      {:error, reason} -> problem(conn, reason)
    end
  end

  def resolve(conn, %{"source" => source, "id" => id} = params) do
    with :ok <- no_actor(params),
         {:ok, text} <- action_text(params["action_text"]),
         {:ok, source} <- source(source) do
      respond(
        conn,
        Attention.act(:resolve, scope(conn), mission_id(conn), source, id, %{reason: text})
      )
    else
      {:error, reason} -> problem(conn, reason)
    end
  end

  # What retry means is the source's: a settlement replay stopped after 6 attempts (#71), quarantined
  # archive entries re-indexed synchronously (DECISIONS #88, ux U49), an unknown-outcome job put
  # back in the queue once the operator confirms it didn't happen (ux U54).
  def retry(conn, %{"source" => source, "id" => id} = params) do
    with :ok <- no_actor(params),
         {:ok, source} <- source(source),
         {:ok, input} <- retry_input(Attention.input_kind(source, :retry), params) do
      respond(conn, Attention.act(:retry, scope(conn), mission_id(conn), source, id, input))
    else
      {:error, reason} -> problem(conn, reason)
    end
  end

  def retry(conn, _params), do: problem(conn, :attention_item_not_found)

  defp retry_input(:none, _params), do: {:ok, %{}}

  defp retry_input(:confirmation, params) do
    with :ok <- confirmed(params["confirmed"]),
         {:ok, note} <- optional_note(params["note"]),
         do: {:ok, %{confirmed: true, note: note}}
  end

  defp retry_input(_unsupported, _params), do: {:error, :attention_item_not_found}

  defp confirmed(true), do: :ok

  defp confirmed(_other),
    do:
      {:error,
       {:invalid_params, %{"confirmed" => "Confirm you've checked that it didn't happen."}}}

  defp optional_note(nil), do: {:ok, nil}
  defp optional_note(note) when is_binary(note) and note == "", do: {:ok, nil}

  defp optional_note(note) when is_binary(note) do
    if String.length(String.trim(note)) > @max_action_text,
      do:
        {:error, {:invalid_params, %{"note" => "must be at most #{@max_action_text} characters"}}},
      else: {:ok, String.trim(note)}
  end

  defp optional_note(_other), do: {:error, {:invalid_params, %{"note" => "must be text"}}}

  # Sources with operator actions (the registered `Cadence.Platform.Attention.Contracts.Source`s
  # that declare some): contact_settlement, contact_start, ingress_backpressure, archive_quarantine,
  # job_outcome_unknown, expired_group, pass_resolution and contact_scid_mismatch.
  defp source(source) do
    if Attention.acts?(source),
      do: {:ok, source},
      else: {:error, :attention_item_not_found}
  end

  defp no_actor(params) do
    case Enum.filter(@actor_keys, &Map.has_key?(params, &1)) do
      [] -> :ok
      keys -> {:error, {:actor_not_assignable, keys}}
    end
  end

  defp action_text(text) when is_binary(text) do
    trimmed = String.trim(text)

    cond do
      trimmed == "" -> {:error, {:invalid_params, %{"action_text" => "is required"}}}
      String.length(trimmed) > @max_action_text -> {:error, {:invalid_params, too_long()}}
      true -> {:ok, trimmed}
    end
  end

  defp action_text(nil), do: {:error, {:invalid_params, %{"action_text" => "is required"}}}
  defp action_text(_other), do: {:error, {:invalid_params, %{"action_text" => "must be text"}}}

  defp too_long, do: %{"action_text" => "must be at most #{@max_action_text} characters"}

  defp respond(conn, {:ok, issue}), do: json(conn, %{data: wire(issue)})

  defp respond(conn, {:ok, issue, extra}),
    do: json(conn, %{data: Map.put(extra, :item, wire(issue))})

  defp respond(conn, {:accepted, issue, extra}) do
    conn
    |> put_status(:accepted)
    |> json(%{data: Map.put(extra, :item, wire(issue))})
  end

  defp respond(conn, {:error, {:retry_not_manual, issue}}),
    do: Problem.respond(conn, :retry_not_manual, %{"item" => wire(issue)})

  # ux U45, #83: who may mark a missed pass as seen, acknowledge lost telemetry.
  defp respond(conn, {:error, {:forbidden, what}}), do: not_operator(conn, what)
  defp respond(conn, {:error, reason}), do: problem(conn, reason)

  defp wire(issue), do: issue.fields.attention

  defp query(conn),
    do: Query.new(scope(conn), mission_id(conn), DateTime.utc_now())

  # ux U45: who may mark a missed pass as seen.
  defp not_operator(conn, what) do
    conn
    |> put_status(:forbidden)
    |> json(Problem.body("forbidden", not_operator_message(what), nil))
  end

  defp not_operator_message(:missed_pass), do: "Operators mark missed passes as seen."
  defp not_operator_message(:lost), do: "Operators acknowledge lost telemetry."

  defp problem(conn, {:invalid_params, details}),
    do: Problem.respond(conn, :invalid_params, details)

  defp problem(conn, {:invalid, %{action: message}}),
    do: Problem.respond(conn, :invalid_params, %{"action_text" => message})

  defp problem(conn, {:actor_not_assignable, keys}),
    do: Problem.respond(conn, :actor_not_assignable, %{"fields" => keys})

  defp problem(conn, :contact_start_not_missed),
    do: Problem.respond(conn, :contact_start_not_missed)

  defp problem(conn, reason)
       when reason in [
              :attention_item_not_found,
              :attention_item_not_open,
              :forbidden,
              :reason_required
            ],
       do: Problem.respond(conn, reason)

  # Anything else a source returns (a store error, say) is a 503, not a crash.
  defp problem(conn, _reason), do: Problem.respond(conn, :attention_unavailable)

  defp scope(conn), do: conn.assigns.current_scope
  defp mission_id(conn), do: conn.assigns.current_mission.mission_id
end
