defmodule Cadence.DataConnections.DataSourceWrites.Contracts.SwitchGuard do
  @moduledoc """
  The guard on switching a platform-wide data binding (DECISIONS #90, ux U53), registered in
  `config :cadence_data_connections, :switch_guard` (ADR-026 section 2).

  A platform-wide binding (no organization) is the default every mission reads for its logical
  source, so a switch moves every mission that falls back to it. Data connections owns the write;
  the guard decides who a switch would move and what must be confirmed and recorded, and the
  Workspace implements it (`Cadence.Workspace.PlatformBindings`). The write asks the guard and names
  no implementation.

    * `shared?/1`: whether the binding is platform-wide, so a switch needs the guard.
    * `check_switch/2`: validates the confirmation params (the reason and the counts the sheet
      showed) against the blast radius counted now; answers what to record, or an error the write
      returns as is (`{:invalid, field, sentence}`, `{:blast_radius_changed, fresh}`).
    * `source_ref/1`: a source as the `from` / `to` the switch records.
    * `payload/4`: the binding event payload for a recorded switch (`from`, `to`, reason, radius).
    * `audit/5`: the platform audit entry for a recorded switch.

  Inversion (DEC-SP-4): config :cadence_data_connections, :switch_guard
  """

  alias Cadence.Flight.DataSources.{DataBinding, DataSource}

  @type checked :: %{reason: binary(), radius: map()}

  @callback shared?(DataBinding.t()) :: boolean()
  @callback check_switch(DataBinding.t(), params :: map()) :: {:ok, checked()} | {:error, term()}
  @callback source_ref(DataSource.t() | binary() | nil) :: map() | nil
  @callback payload(from :: map(), to :: map(), reason :: binary(), radius :: map()) :: map()
  @callback audit(
              persisted :: DataBinding.t(),
              from :: map(),
              to :: map(),
              checked(),
              actor_id :: binary()
            ) :: :ok | {:error, :audit_unavailable}
end
