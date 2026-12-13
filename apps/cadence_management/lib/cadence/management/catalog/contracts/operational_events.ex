defmodule Cadence.Management.Catalog.Contracts.OperationalEvents do
  @moduledoc """
  Operational events of the catalog (the operational event vocabulary of this feature).

  `catalog_revision_registered` is built from a `Catalog.Revision`; its payload carries the revision
  ids, number, label, family, content hash and notes, which the catalog-revision interval projection in
  Reads reads.
  """

  @behaviour Cadence.Platform.OperationalEvents.Contracts.Vocabulary

  import Cadence.Platform.OperationalEvents.Contracts.Fields, only: [compact: 1]

  alias Cadence.Management.Catalog.Contracts.Revision
  alias Cadence.Platform.OperationalEvents.Contracts.Event

  @impl true
  def kinds, do: [%{kind: :catalog_revision_registered, retention: :kept}]

  @impl true
  def subject_kinds, do: [:catalog_revision]

  @impl true
  def source_record_kinds, do: [:catalog_revision]

  @spec from_catalog_revision(Revision.t(), DateTime.t()) :: Event.t()
  def from_catalog_revision(%Revision{} = revision, %DateTime{} = occurred_at) do
    occurred_at = DateTime.truncate(occurred_at, :microsecond)

    Event.new(%{
      event_id: "operational_event:catalog_revision:#{revision.catalog_revision_id}",
      organization_id: revision.organization_id,
      mission_id: revision.mission_id,
      occurred_at: occurred_at,
      recorded_at: occurred_at,
      effective_at: occurred_at,
      category: :catalog,
      kind: :catalog_revision_registered,
      severity: :info,
      actor: catalog_revision_actor(revision.created_by),
      subject: %{kind: :catalog_revision, id: revision.catalog_revision_id},
      scope: catalog_revision_scope(revision),
      causality: %{
        correlation_id: revision.catalog_database_id,
        source_record_kind: :catalog_revision,
        source_record_id: revision.catalog_revision_id,
        import_run_id: revision.import_run_id
      },
      payload: %{
        catalog_revision_id: revision.catalog_revision_id,
        catalog_database_id: revision.catalog_database_id,
        revision_number: revision.revision_number,
        revision_label: revision.revision_label,
        catalog_family: revision.catalog_family,
        artifact_id: revision.artifact_id,
        import_run_id: revision.import_run_id,
        mission_model_layer_id: revision.mission_model_layer_id,
        mission_model_revision_id: revision.mission_model_revision_id,
        content_sha256: revision.content_sha256,
        notes: revision.notes,
        revision_metadata: revision.metadata
      },
      current: %{
        catalog_revision_id: revision.catalog_revision_id,
        catalog_database_id: revision.catalog_database_id,
        revision_number: revision.revision_number,
        revision_label: revision.revision_label,
        catalog_family: revision.catalog_family,
        mission_model_revision_id: revision.mission_model_revision_id
      },
      metadata: revision.metadata
    })
  end

  defp catalog_revision_actor(created_by) when is_map(created_by) do
    created_by
    |> catalog_revision_actor_id()
    |> actor_from_identity()
  end

  defp catalog_revision_actor(_created_by), do: %{kind: :system}

  defp catalog_revision_actor_id(created_by) do
    cond do
      present_text?(Map.get(created_by, "user_id")) ->
        {:user, Map.fetch!(created_by, "user_id")}

      present_text?(Map.get(created_by, :user_id)) ->
        {:user, Map.fetch!(created_by, :user_id)}

      present_text?(Map.get(created_by, "service_identity_id")) ->
        {:service, Map.fetch!(created_by, "service_identity_id")}

      present_text?(Map.get(created_by, :service_identity_id)) ->
        {:service, Map.fetch!(created_by, :service_identity_id)}

      true ->
        nil
    end
  end

  defp actor_from_identity({kind, id}), do: %{kind: kind, id: id}
  defp actor_from_identity(nil), do: %{kind: :system}

  defp present_text?(value), do: is_binary(value) and value != ""

  defp catalog_revision_scope(%Revision{} = revision) do
    %{
      catalog_database_id: revision.catalog_database_id,
      catalog_family: revision.catalog_family
    }
    |> compact()
  end
end
