defmodule Cadence.Platform.ScopedReadUpdates do
  @moduledoc """
  Scoped read invalidations shared by management and execution transaction owners.

  An event is `{event, organization_id, mission_id}` on the mission's topic for the event. The
  events in `@scoped_events` (`:commanding_changed`) also say what they are about: they are
  `{event, organization_id, mission_id, scope}`, with `scope` either `{:group, command_group_id}`
  or `{:groups, ids}` (a change to the requests of several groups), `:ungrouped` (a change to
  requests that are in no group: no group view depends on it, so it goes to the mission topic
  only), or `:all` (a change that cannot say, which includes every caller that does not pass one). They
  go to the mission topic (for the mission channel, which wants every change) and to a topic of
  the group: `...:group:<id>` for `{:group, id}`, `...:group:*` for `:all`. A channel about one
  group subscribes `subscribe_group/3`, its group's topic and `group:*`, and so wakes for its own
  group and for changes that cannot say, and for no other group's. A caller that holds several
  groups publishes a list of scopes (`scopes_of/1`), one message each.
  """

  alias Cadence.Platform.Repo
  @pubsub Cadence.PubSub

  @scoped_events [:commanding_changed]

  @typedoc "What a scoped event is about."
  @type scope :: :all | :ungrouped | {:group, binary()} | {:groups, [binary()]}

  @doc """
  The scope of a change to something that may belong to a group (`nil`: it does not, so no group
  view depends on it: `:ungrouped`, the mission topic only).
  """
  @spec group_scope(binary() | nil) :: scope()
  def group_scope(command_group_id) when is_binary(command_group_id),
    do: {:group, command_group_id}

  def group_scope(nil), do: :ungrouped

  @doc """
  The scopes of a change to requests with these group ids (`nil`: a request in no group): one
  `{:groups, ids}` for the groups, and `:ungrouped` when any request has none.
  """
  @spec scopes_of([binary() | nil]) :: [scope()]
  def scopes_of(group_ids) do
    group_ids = Enum.uniq(group_ids)

    case Enum.reject(group_ids, &is_nil/1) do
      [] -> []
      ids -> [{:groups, Enum.sort(ids)}]
    end ++ if(nil in group_ids, do: [:ungrouped], else: [])
  end

  def subscribe(event, organization_id, mission_id) when is_atom(event),
    do: Phoenix.PubSub.subscribe(@pubsub, topic(event, organization_id, mission_id))

  def unsubscribe(event, organization_id, mission_id) when is_atom(event),
    do: Phoenix.PubSub.unsubscribe(@pubsub, topic(event, organization_id, mission_id))

  @doc """
  Subscribes the caller to a scoped event for one group: the messages about the group and those
  that cannot say what they are about.
  """
  @spec subscribe_group(atom(), binary(), binary(), binary()) :: :ok
  def subscribe_group(event, organization_id, mission_id, group_id)
      when event in @scoped_events do
    with :ok <-
           Phoenix.PubSub.subscribe(
             @pubsub,
             group_topic(event, organization_id, mission_id, group_id)
           ) do
      Phoenix.PubSub.subscribe(@pubsub, group_topic(event, organization_id, mission_id, "*"))
    end
  end

  # Nested stores leave notification to their outer transaction owner. A rolled-back
  # transaction must never announce a write to another connection.
  def publish_result({:ok, _} = result, event, organization_id, mission_id) when is_atom(event) do
    publish(event, organization_id, mission_id)
    result
  end

  def publish_result(result, _, _, _), do: result

  @doc "`publish_result/4` for a scoped event that knows what it is about."
  @spec publish_result(term(), atom(), binary(), binary(), scope() | [scope()]) :: term()
  def publish_result({:ok, _} = result, event, organization_id, mission_id, scope)
      when event in @scoped_events do
    publish(event, organization_id, mission_id, scope)
    result
  end

  def publish_result(result, _, _, _, _), do: result

  @doc "Publishes an event. A scoped event published without a scope is `:all`."
  def publish(event, organization_id, mission_id) when event in @scoped_events,
    do: publish(event, organization_id, mission_id, :all)

  def publish(event, organization_id, mission_id) when is_atom(event) do
    if announce?() do
      Phoenix.PubSub.broadcast(
        @pubsub,
        topic(event, organization_id, mission_id),
        {event, organization_id, mission_id}
      )
    end

    :ok
  end

  @doc """
  Publishes a scoped event (`:commanding_changed`): to the mission topic and to the topic of each
  group the scope names (`group:<id>`), or `group:*` for `:all`; `:ungrouped` goes to the mission
  topic only. A list of scopes is one message each.
  """
  @spec publish(atom(), binary(), binary(), scope() | [scope()]) :: :ok
  def publish(event, organization_id, mission_id, scopes)
      when event in @scoped_events and is_list(scopes) do
    Enum.each(scopes, &publish(event, organization_id, mission_id, &1))
  end

  def publish(event, organization_id, mission_id, scope) when event in @scoped_events do
    if announce?() do
      message = {event, organization_id, mission_id, scope}

      Enum.each(
        [
          topic(event, organization_id, mission_id)
          | scope_topics(event, organization_id, mission_id, scope)
        ],
        &Phoenix.PubSub.broadcast(@pubsub, &1, message)
      )
    end

    :ok
  end

  defp announce?, do: !Repo.in_transaction?() && Process.whereis(@pubsub)

  defp topic(event, org, mission), do: "read-updates:#{event}:#{org}:#{mission}"

  defp scope_topics(event, org, mission, {:group, id}), do: [group_topic(event, org, mission, id)]
  defp scope_topics(event, org, mission, :all), do: [group_topic(event, org, mission, "*")]
  defp scope_topics(_event, _org, _mission, :ungrouped), do: []

  defp scope_topics(event, org, mission, {:groups, ids}),
    do: Enum.map(ids, &group_topic(event, org, mission, &1))

  defp group_topic(event, org, mission, group),
    do: topic(event, org, mission) <> ":group:" <> group
end
