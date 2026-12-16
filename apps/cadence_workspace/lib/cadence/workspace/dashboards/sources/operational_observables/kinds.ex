defmodule Cadence.Workspace.Dashboards.Sources.OperationalObservables.Kinds do
  @moduledoc """
  The registry of operational observable kinds.

  The deployment lists the kind modules in `config :cadence_workspace, :operational_observable_kinds`
  (the Reads layer's `config/layer.exs`); each implements
  `Cadence.Contribution.Dashboards.ObservableKind` and belongs to the area that owns
  its data. This module is the only reader of that list: the product policy, revision policy,
  aggregate products and capability catalog ask it, so the source names no kind.

  Registration order is the order aggregate products emit their frames. The catalog lists (supported
  products, backing contracts, backed observable ids, aggregate observable ids) are ordered by the
  `:order` positions the products declare, not by registration.
  """

  alias Cadence.Contribution.Dashboards.ObservableKind

  @aggregates %{
    operational_latest: %{
      sampling: :latest,
      shape: :matrix,
      product_family: :operational_latest,
      supported: 20
    },
    operational_state_history: %{
      sampling: :event_history,
      shape: :events,
      product_family: :operational_state,
      supported: 21
    },
    operational_metric_history: %{
      sampling: :raw_series,
      shape: :wide,
      product_family: :operational_metric,
      supported: 19
    }
  }

  @doc "The registered kind modules, in registration order."
  @spec modules() :: [module()]
  def modules, do: Application.fetch_env!(:cadence_workspace, :operational_observable_kinds)

  @doc "Every product of every registered kind, in registration order."
  @spec products() :: [ObservableKind.product()]
  def products, do: Enum.flat_map(modules(), & &1.products())

  @doc "The registered product named `product`, or `nil`."
  @spec product(atom()) :: ObservableKind.product() | nil
  def product(product) when is_atom(product), do: Enum.find(products(), &(&1.product == product))

  @doc "The products selected by `sampling`, in registration order."
  @spec products(atom()) :: [ObservableKind.product()]
  def products(sampling), do: Enum.filter(products(), &(&1.sampling == sampling))

  @doc """
  The registered product that backs every one of `observables` for `sampling`, if one does.
  """
  @spec product_for(atom(), term()) :: ObservableKind.product() | nil
  def product_for(sampling, observables) when is_list(observables) and observables != [] do
    Enum.find(products(sampling), fn product ->
      Enum.all?(observables, &(&1 in product.observables))
    end)
  end

  def product_for(_sampling, _observables), do: nil

  @doc "The aggregate products and the sampling, shape and family each advertises."
  @spec aggregates() :: %{ObservableKind.aggregate() => map()}
  def aggregates, do: @aggregates

  @doc "The products whose frames `aggregate` folds, in registration order."
  @spec aggregate_products(ObservableKind.aggregate()) :: [ObservableKind.product()]
  def aggregate_products(aggregate), do: Enum.filter(products(), &(aggregate in &1.aggregates))

  @doc "The products selected by `sampling`, in their backing-contract order."
  @spec contract_products(atom()) :: [ObservableKind.product()]
  def contract_products(sampling),
    do: sampling |> products() |> Enum.sort_by(& &1.order.contract)

  @doc "The observable ids `aggregate` backs, in the order its catalog lists them."
  @spec aggregate_observables(ObservableKind.aggregate()) :: [binary()]
  def aggregate_observables(aggregate) do
    key =
      case aggregate do
        :operational_latest -> :observables
        :operational_state_history -> :state
        :operational_metric_history -> :contract
      end

    aggregate
    |> aggregate_products()
    |> Enum.sort_by(& &1.order[key])
    |> Enum.flat_map(& &1.observables)
    |> Enum.uniq()
  end

  @doc "Every observable id a registered product backs, in catalog order."
  @spec observables() :: [binary()]
  def observables do
    products()
    |> Enum.sort_by(& &1.order.observables)
    |> Enum.flat_map(& &1.observables)
    |> Enum.uniq()
  end

  @doc "Every product the source resolves, aggregates included, in catalog order."
  @spec supported_products() :: [atom()]
  def supported_products do
    registered = Enum.map(products(), &{&1.order.supported, &1.product})
    aggregates = Enum.map(@aggregates, fn {aggregate, spec} -> {spec.supported, aggregate} end)

    (registered ++ aggregates) |> Enum.sort() |> Enum.map(&elem(&1, 1))
  end

  @doc "Every registered revision family, in registration order."
  @spec revision_families() :: [ObservableKind.revision_family()]
  def revision_families, do: Enum.flat_map(modules(), & &1.revision_families())

  @doc "The default revision callbacks, keyed by family."
  @spec default_revision_funs() :: [{atom(), ObservableKind.revision_fun()}]
  def default_revision_funs, do: Enum.map(revision_families(), &{&1.family, &1.default})
end
