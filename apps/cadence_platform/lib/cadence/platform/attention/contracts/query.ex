defmodule Cadence.Platform.Attention.Contracts.Query do
  @moduledoc """
  What a source answers about: one mission, as one viewer, at one instant. Built once per load, so
  every source ranks against the same `now`.
  """

  alias Cadence.Platform.Auth.Contracts.Scope

  @enforce_keys [:scope, :organization_id, :mission_id, :now]
  defstruct [:scope, :organization_id, :mission_id, :now, :viewer_user_id]

  @type t :: %__MODULE__{
          scope: Scope.t(),
          organization_id: binary(),
          mission_id: binary(),
          now: DateTime.t(),
          viewer_user_id: binary() | nil
        }

  @doc "The query for `scope`'s organization and `mission_id`."
  @spec new(Scope.t(), binary(), DateTime.t()) :: t()
  def new(%Scope{} = scope, mission_id, %DateTime{} = now) do
    %__MODULE__{
      scope: scope,
      organization_id: scope.organization_id,
      mission_id: mission_id,
      now: now,
      viewer_user_id: scope.user && scope.user.user_id
    }
  end
end
