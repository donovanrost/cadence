defmodule Cadence.Management.Catalog.Contracts.Revision do
  @moduledoc """
  Immutable imported version of a catalog database.
  """

  alias Cadence.Boundary.Ids
  alias Cadence.Management.Catalog.Contracts.Artifact

  @type t :: %__MODULE__{
          catalog_revision_id: binary(),
          organization_id: binary() | nil,
          mission_id: binary(),
          catalog_database_id: binary(),
          revision_number: pos_integer(),
          revision_label: binary(),
          catalog_family: Artifact.catalog_family(),
          artifact_id: binary(),
          import_run_id: binary(),
          mission_model_layer_id: binary() | nil,
          mission_model_revision_id: binary(),
          content_sha256: binary(),
          created_by: map(),
          notes: binary() | nil,
          metadata: map(),
          inserted_at: DateTime.t() | nil
        }

  defstruct [
    :catalog_revision_id,
    :organization_id,
    :mission_id,
    :catalog_database_id,
    :revision_number,
    :revision_label,
    :catalog_family,
    :artifact_id,
    :import_run_id,
    :mission_model_layer_id,
    :mission_model_revision_id,
    :content_sha256,
    :notes,
    :inserted_at,
    created_by: %{},
    metadata: %{}
  ]

  # ux U25 / Profile.md P3 (611078ce): "rev 4 · imported 11-10", or "rev 4 · <source>" when the
  # import date isn't known. Never "rN": that's a change-set revision ("since r3" on the same row).
  @doc "The revision's words for a choice list: `rev 4 · imported 11-10`, `rev 4 · earendil.xtce` or `rev 4`."
  @spec label(map()) :: binary()
  def label(%{revision_number: number} = revision) do
    case {revision.inserted_at, (revision.metadata || %{})["source_artifact_name"]} do
      {%{} = at, _source} -> "rev #{number} · imported " <> Calendar.strftime(at, "%m-%d")
      {nil, source} when is_binary(source) -> "rev #{number} · #{source}"
      {nil, nil} -> "rev #{number}"
    end
  end

  @spec new(map()) :: t()
  def new(attrs) when is_map(attrs) do
    %__MODULE__{
      catalog_revision_id: get(attrs, :catalog_revision_id) || Ids.new("catalog_revision"),
      organization_id: get(attrs, :organization_id),
      mission_id: fetch!(attrs, :mission_id),
      catalog_database_id: fetch!(attrs, :catalog_database_id),
      revision_number: fetch!(attrs, :revision_number),
      revision_label: fetch!(attrs, :revision_label),
      catalog_family: fetch!(attrs, :catalog_family),
      artifact_id: fetch!(attrs, :artifact_id),
      import_run_id: fetch!(attrs, :import_run_id),
      mission_model_layer_id: get(attrs, :mission_model_layer_id),
      mission_model_revision_id: fetch!(attrs, :mission_model_revision_id),
      content_sha256: fetch!(attrs, :content_sha256),
      created_by: get(attrs, :created_by, %{}),
      notes: get(attrs, :notes),
      metadata: get(attrs, :metadata, %{}),
      inserted_at: get(attrs, :inserted_at)
    }
  end

  defp fetch!(attrs, key) do
    Map.fetch!(attrs, key)
  rescue
    KeyError ->
      Map.fetch!(attrs, Atom.to_string(key))
  end

  defp get(attrs, key, default \\ nil) do
    Map.get(attrs, key, Map.get(attrs, Atom.to_string(key), default))
  end
end
