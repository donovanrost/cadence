defmodule Cadence.Management.Applications.SettingsProvider do
  @moduledoc "Domain-owned values and writes for a registered settings section."

  alias Cadence.Platform.Auth.Contracts.Scope

  @callback settings_snapshot(binary(), binary() | nil) :: map()
  @callback save(Scope.t(), binary() | nil, binary(), map()) ::
              {:ok, struct()} | {:error, term()}
end
