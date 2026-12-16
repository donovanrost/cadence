defmodule Cadence.Contribution.Dashboards.ObservableKind do
  @moduledoc """
  The contract of one operational observable kind.

  A kind is the part of the `operational_observables` logical source that one product area owns:
  the observable ids it backs, the products it resolves for them, and the revision callbacks that
  key their runtime cache. The owning area implements this behaviour in its own feature
  (`Cadence.GroundNetwork.GroundNetworkObservables.Connection`, `Cadence.Commanding.CommandObservables.CommandQueueDepth`,
  ...) and the deployment registers it in `config :cadence_workspace, :operational_observable_kinds`.
  The source, its product policy, its revision policy and the aggregate products read the
  registry (`Cadence.Workspace.Dashboards.Sources.OperationalObservables.Kinds`) and name no kind.

  Registration order is the order aggregate products emit their frames; each product's `:order`
  fixes its place in the catalog lists.
  """

  alias Cadence.Contribution.Dashboards.{Frame, PlannedSourceRequest}

  @typedoc "The aggregate products that fold several kinds' frames into one result."
  @type aggregate ::
          :operational_latest | :operational_state_history | :operational_metric_history

  @typedoc "Resolves one product: a single frame for matrix and event products, a list for series."
  @type resolver ::
          (PlannedSourceRequest.t(), binary(), binary(), map(), keyword(), keyword() ->
             Frame.t() | [Frame.t()])

  @type revision_fun :: (binary(), binary(), keyword() -> binary() | nil)

  @typedoc """
    * `:product`: the product atom a request resolves to.
    * `:sampling`: the sampling mode that selects it; `:constellation_health` has no observables.
    * `:shape`: the frame shape the capability catalog advertises; `nil` for constellation health.
    * `:product_family`: the family the capability catalog groups it under.
    * `:observables`: the observable ids the product backs.
    * `:revision_family`: the `t:revision_family/0` family keying its data revision, or `nil`.
    * `:resolve`: its resolver, and `:frames` says whether it returns one frame or a list.
    * `:aggregates`: the aggregate products that include its frames (and observables).
    * `:order`: where the product sits in the catalog lists, each a position in its own list:
      `:supported` in the capability's supported products, `:contract` in its sampling group's
      backing contracts (and the metric aggregate's observables), `:observables` in the backed
      observable ids (and the latest aggregate's), `:state` in the state-history aggregate's
      observables. Registration order only decides the order aggregate frames are emitted.
  """
  @type product :: %{
          required(:product) => atom(),
          required(:sampling) => :latest | :event_history | :raw_series | :constellation_health,
          required(:shape) => :matrix | :events | :wide | nil,
          required(:product_family) => atom() | nil,
          required(:observables) => [binary()],
          required(:revision_family) => atom() | nil,
          required(:resolve) => resolver(),
          required(:frames) => :one | :many,
          required(:aggregates) => [aggregate()],
          required(:order) => %{
            required(:supported) => non_neg_integer(),
            required(:contract) => non_neg_integer(),
            required(:observables) => non_neg_integer(),
            optional(:state) => non_neg_integer()
          }
        }

  @typedoc """
    * `:family`: the revision family name, also the key of its default callback.
    * `:option`: the option key a caller overrides the revision callback with.
    * `:default`: the default revision callback.
    * `:observables`: the observable ids that include the family in an aggregate revision.
    * `:aggregates`: for each aggregate revision the family joins, the label its revision carries
      in the aggregate fingerprint.
  """
  @type revision_family :: %{
          required(:family) => atom(),
          required(:option) => atom(),
          required(:default) => revision_fun(),
          required(:observables) => [binary()],
          required(:aggregates) => %{optional(aggregate()) => atom()}
        }

  @callback products() :: [product()]
  @callback revision_families() :: [revision_family()]
end
