defmodule Cadence.Dashboards.DocumentMigration do
  @moduledoc """
  Migration boundary for persisted dashboard document maps.

  Migrations operate on raw decoded JSON maps before they become
  `Cadence.Dashboards.Document` structs. That keeps schema evolution explicit and
  lets the store record a migration snapshot when persisted JSON changes.
  """

  alias Cadence.Dashboards.Document

  @current_schema_version 1

  defmodule Result do
    @moduledoc """
    Result of migrating a raw dashboard document map.
    """

    @type t :: %__MODULE__{
            document: Document.t(),
            changed?: boolean(),
            migrations: [binary()],
            source_schema_version: non_neg_integer() | nil,
            target_schema_version: pos_integer()
          }

    defstruct [
      :document,
      changed?: false,
      migrations: [],
      source_schema_version: nil,
      target_schema_version: 1
    ]
  end

  @type result :: {:ok, Result.t()} | {:error, term()}

  @spec current_schema_version() :: pos_integer()
  def current_schema_version, do: @current_schema_version

  @spec migrate_map(map()) :: result()
  def migrate_map(attrs) when is_map(attrs) do
    with {:ok, source_schema_version} <- source_schema_version(attrs),
         {:ok, migrated_attrs, migrations} <- migrate_attrs(attrs, source_schema_version) do
      {:ok,
       %Result{
         document: Document.from_map(migrated_attrs),
         changed?: migrations != [],
         migrations: migrations,
         source_schema_version: source_schema_version,
         target_schema_version: @current_schema_version
       }}
    end
  end

  @spec migrate_document(Document.t()) :: {:ok, Result.t()}
  def migrate_document(%Document{} = document) do
    {:ok,
     %Result{
       document: document,
       changed?: false,
       migrations: [],
       source_schema_version: document.schema_version,
       target_schema_version: @current_schema_version
     }}
  end

  defp source_schema_version(attrs) do
    case get_attr(attrs, :schema_version) do
      nil -> {:ok, @current_schema_version}
      version when is_integer(version) and version >= 0 -> {:ok, version}
      version when is_binary(version) -> parse_schema_version(version)
      version -> {:error, {:invalid_dashboard_document_schema_version, version}}
    end
  end

  defp parse_schema_version(version) do
    case Integer.parse(version) do
      {parsed, ""} when parsed >= 0 -> {:ok, parsed}
      _invalid -> {:error, {:invalid_dashboard_document_schema_version, version}}
    end
  end

  defp migrate_attrs(attrs, @current_schema_version), do: {:ok, attrs, []}

  defp migrate_attrs(_attrs, version) do
    {:error, {:unsupported_dashboard_document_schema_version, version}}
  end

  defp get_attr(attrs, key) when is_map(attrs),
    do: Map.get(attrs, key, Map.get(attrs, to_string(key)))
end
