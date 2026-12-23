defmodule Cadence.Contribution.Audit.Event do
  @moduledoc """
  The shape of one organization audit event, shared by the sources: the id the console keys it by
  (`kind:target kind:target id:microsecond`), UTC time, actor, sentence, target, mission and reason.
  A source asked for `{:missions, ids}` sets `mission_id:` (a binary); the projection turns it into
  the `mission` ref and removes it.
  """

  @spec new(String.t(), DateTime.t() | NaiveDateTime.t(), map() | nil, String.t(), keyword()) ::
          map()
  def new(kind, at, actor, action, opts) do
    %{
      id:
        "#{kind}:#{Keyword.get(opts, :target, %{})[:kind]}:#{Keyword.get(opts, :target, %{})[:id]}:#{DateTime.to_unix(to_utc(at), :microsecond)}",
      at: to_utc(at),
      actor: actor,
      kind: kind,
      action: action,
      target: Keyword.get(opts, :target),
      mission: Keyword.get(opts, :mission),
      mission_id: Keyword.get(opts, :mission_id),
      reason: Keyword.get(opts, :reason)
    }
  end

  @doc "A user actor from an id, or nil without one."
  @spec user(term()) :: map() | nil
  def user(id) when is_binary(id), do: %{kind: "user", id: id, name: nil}
  def user(_none), do: nil

  @doc "Actor from an actor document (string keys) or an actor map."
  @spec actor(term()) :: map() | nil
  def actor(%{"actor_kind" => kind} = doc),
    do: %{kind: kind, id: doc["user_id"] || doc["id"], name: doc["name"]}

  def actor(%{"kind" => kind} = doc),
    do: %{kind: kind, id: doc["id"] || doc["user_id"], name: doc["name"] || doc["display_name"]}

  def actor(%{kind: _} = actor), do: actor
  def actor(_none), do: nil

  @spec to_utc(DateTime.t() | NaiveDateTime.t()) :: DateTime.t()
  def to_utc(%DateTime{} = at), do: at
  def to_utc(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")
end
