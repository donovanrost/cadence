defmodule Cadence.Workspace.Dashboards.Sources.OperationalObservables.RevisionPolicy do
  @moduledoc """
  Selects and aggregates data revisions for operational observable products.

  Provider callbacks remain owned by the source adapter. This module owns the
  product-to-family routing and stable multi-family revision fingerprints used
  by source facts and runtime cache identity.
  """

  alias Cadence.Workspace.Dashboards.RuntimeCacheKey
  alias Cadence.Workspace.Dashboards.Sources.OperationalObservables.Kinds

  @type revision_fun :: (binary(), binary(), keyword() -> binary() | nil)

  @spec data_revision(
          atom(),
          [binary()],
          binary(),
          binary(),
          keyword(),
          keyword(),
          keyword(revision_fun())
        ) :: binary() | nil
  def data_revision(
        product,
        observables,
        organization_id,
        mission_id,
        adapter_opts,
        opts,
        default_funs
      ) do
    case product do
      :operational_latest ->
        aggregate_revision(
          "operational_latest",
          aggregate_families(:operational_latest, observables),
          organization_id,
          mission_id,
          adapter_opts,
          opts,
          default_funs
        )

      :operational_state_history ->
        aggregate_revision(
          "operational_state_history",
          aggregate_families(:operational_state_history, observables),
          organization_id,
          mission_id,
          adapter_opts,
          opts,
          default_funs
        )

      :operational_metric_history ->
        aggregate_revision(
          "operational_metric_history",
          aggregate_families(:operational_metric_history, observables),
          organization_id,
          mission_id,
          adapter_opts,
          opts,
          default_funs
        )

      product ->
        product
        |> product_family()
        |> revision_for_family(
          organization_id,
          mission_id,
          adapter_opts,
          opts,
          default_funs
        )
    end
  end

  defp product_family(product) do
    case Kinds.product(product) do
      %{revision_family: family} -> family
      nil -> nil
    end
  end

  # The registered families an aggregate revision folds for the requested observables, each
  # under the label its fingerprint carries.
  defp aggregate_families(aggregate, observables) do
    for family <- Kinds.revision_families(),
        Map.has_key?(family.aggregates, aggregate),
        Enum.any?(observables, &(&1 in family.observables)),
        do: Map.fetch!(family.aggregates, aggregate)
  end

  defp aggregate_revision(
         prefix,
         families,
         organization_id,
         mission_id,
         adapter_opts,
         opts,
         default_funs
       ) do
    revisions =
      Enum.reduce(families, [], fn family, revisions ->
        case revision_for_family(
               family,
               organization_id,
               mission_id,
               adapter_opts,
               opts,
               default_funs
             ) do
          revision when is_binary(revision) and revision != "" ->
            [{family, revision} | revisions]

          _other ->
            revisions
        end
      end)

    combined_revision(revisions, prefix)
  end

  defp revision_for_family(
         nil,
         _organization_id,
         _mission_id,
         _adapter_opts,
         _opts,
         _default_funs
       ),
       do: nil

  defp revision_for_family(
         family,
         organization_id,
         mission_id,
         adapter_opts,
         opts,
         default_funs
       ) do
    revision_family = revision_family(family)

    revision_fun =
      Keyword.get(
        opts,
        revision_family.option,
        Keyword.fetch!(default_funs, revision_family.family)
      )

    revision_fun.(organization_id, mission_id, adapter_opts)
  end

  # The family a label names: its own name, or the label an aggregate fingerprint gives it.
  defp revision_family(label) do
    Enum.find(Kinds.revision_families(), fn family ->
      family.family == label or label in Map.values(family.aggregates)
    end) || raise KeyError, key: label, term: Kinds.revision_families()
  end

  defp combined_revision([], _prefix), do: nil

  defp combined_revision(revisions, prefix) do
    prefix <>
      ":" <>
      RuntimeCacheKey.fingerprint(%{
        family_revisions: Enum.sort_by(revisions, &elem(&1, 0))
      })
  end
end
