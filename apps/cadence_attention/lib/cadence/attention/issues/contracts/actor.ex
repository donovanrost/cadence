defmodule Cadence.Attention.Issues.Contracts.Actor do
  @moduledoc """
  The act side of an attention source: the write behind an operator action, in the area feature
  that owns the data (Attention writes nothing).

  The composition root lists the module under `config :cadence_attention, :attention_actors`. One
  module may serve several sources (`sources/0`). `act/7` writes, audits and publishes
  `:attention_changed` as the owner's functions always did, and answers with an `outcome` only the
  source's `outcome/4` reads. `before` is the issue as it was before the write (when the source can
  find one by key). `Cadence.Attention.Issues.act/6` has authorized `:operate_mission` first.

  Errors are the atoms the console already maps, or `{:forbidden, what}` for a refusal with its own
  words.

  Inversion (DEC-SP-4): config :cadence_attention, :attention_actors
  """

  alias Cadence.Attention.Issues.Contracts.{Action, Issue}
  alias Cadence.Platform.Auth.Contracts.Scope

  @callback sources() :: [String.t()]
  @callback act(
              Action.name(),
              source :: String.t(),
              Scope.t(),
              mission :: binary(),
              key :: binary(),
              input :: map(),
              before :: Issue.t() | nil
            ) :: {:ok, outcome :: term()} | {:error, term()}
end
