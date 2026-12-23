defmodule Cadence.Platform.Audited do
  @moduledoc """
  An audited record of a kind was committed for an organization (R108c). One EventBus publish, no
  read and no event text: the fact says which organization and which kind, never what changed.
  The organization audit (Workspace) subscribes and refreshes its entries; an area that writes an
  audited record publishes this fact beside its write and names no downstream area.

  `kinds/0` is the vocabulary of the audit log's `kind` (the console's `kinds` filter). A site
  that is missed is a latency bug, not a wrong answer: the audit's own bound still rebuilds.
  """

  alias Cadence.Platform.EventBus

  @kinds ~w(config commanding access alarms contacts data provider_accounts account platform)

  @enforce_keys [:organization_id, :kind]
  defstruct [:organization_id, :kind, :mission_id]

  @type kind :: String.t()
  @type t :: %__MODULE__{
          organization_id: binary(),
          kind: kind(),
          mission_id: binary() | nil
        }

  @topic {:cadence, :platform, :audited}

  @doc "The event kinds an audited record can have."
  @spec kinds() :: [kind()]
  def kinds, do: @kinds

  @spec subscribe(EventBus.server()) :: :ok
  def subscribe(event_bus \\ EventBus), do: EventBus.subscribe(event_bus, @topic, self())

  @doc "Announces a committed audited record. Call it after the write's transaction."
  @spec publish(binary(), kind(), binary() | nil) :: :ok
  def publish(organization_id, kind, mission_id \\ nil)
      when is_binary(organization_id) and kind in @kinds do
    EventBus.publish(@topic, %__MODULE__{
      organization_id: organization_id,
      kind: kind,
      mission_id: mission_id
    })
  end

  @doc "Publishes after a successful `:ok` or `{:ok, ...}` write result and returns the result unchanged."
  @spec publish_result(term(), binary(), kind(), binary() | nil) :: term()
  def publish_result(result, organization_id, kind, mission_id \\ nil)

  def publish_result(result, organization_id, kind, mission_id)
      when is_tuple(result) and elem(result, 0) == :ok do
    :ok = publish(organization_id, kind, mission_id)
    result
  end

  def publish_result(:ok, organization_id, kind, mission_id) do
    :ok = publish(organization_id, kind, mission_id)
    :ok
  end

  def publish_result(result, _organization_id, _kind, _mission_id), do: result
end
