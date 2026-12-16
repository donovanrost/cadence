defmodule Cadence.Contribution.Settings.Provider do
  @moduledoc """
  Domain-owned values and writes for a registered settings section.

  `save/4` takes the caller's `Cadence.Platform.Auth.Contracts.Scope` (a library cannot name it, so the
  callback types it as a struct).
  """

  @callback settings_snapshot(binary(), binary() | nil) :: map()
  @callback save(struct(), binary() | nil, binary(), map()) ::
              {:ok, struct()} | {:error, term()}
end
