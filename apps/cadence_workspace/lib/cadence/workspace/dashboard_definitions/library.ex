defmodule Cadence.Workspace.DashboardDefinitions.Library do
  @moduledoc """
  The reusable widget library: items and their immutable versions.

  All reads are organization and mission scoped. Library consumers always pin an exact version;
  resolution never substitutes the latest version.
  """

  import Ecto.Query

  alias Cadence.Workspace.DashboardDefinitions.Contracts.{
    DashboardLibraryVersion,
    Document,
    Placement,
    ValidationResult,
    WidgetDef
  }

  alias Cadence.Workspace.DashboardDefinitions.DashboardLibraryItem

  alias Cadence.Boundary.Ids
  alias Cadence.Platform.Repo

  @spec create_library_item(binary(), binary(), map(), keyword()) ::
          {:ok, DashboardLibraryItem.t()} | {:error, term()}
  def create_library_item(organization_id, mission_id, attrs, opts \\ []) do
    case validate_widget_definition(attrs["widget_definition"] || attrs[:widget_definition]) do
      {:ok, widget_definition} ->
        create_library_item_transaction(
          organization_id,
          mission_id,
          attrs,
          widget_definition,
          opts
        )

      {:error, _reason} = error ->
        error
    end
  end

  @spec add_library_version(binary(), binary(), binary(), map(), keyword()) ::
          {:ok, DashboardLibraryItem.t()} | {:error, term()}
  def add_library_version(organization_id, mission_id, item_id, widget_definition, opts \\ []) do
    case validate_widget_definition(widget_definition) do
      {:ok, widget_definition} ->
        add_library_version_transaction(
          organization_id,
          mission_id,
          item_id,
          widget_definition,
          opts
        )

      {:error, _reason} = error ->
        error
    end
  end

  @spec list_library_items(binary(), binary()) :: [DashboardLibraryItem.t()]
  def list_library_items(organization_id, mission_id) do
    DashboardLibraryItem
    |> where(
      [item],
      item.organization_id == ^organization_id and item.mission_id == ^mission_id and
        is_nil(item.retired_at)
    )
    |> order_by([item], asc: item.name)
    |> Repo.all()
  end

  @spec list_library_versions(binary()) :: [DashboardLibraryVersion.t()]
  def list_library_versions(item_id) do
    DashboardLibraryVersion
    |> where([version], version.dashboard_library_item_id == ^item_id)
    |> order_by([version], desc: version.version)
    |> Repo.all()
  end

  @spec fetch_library_version(binary(), binary(), binary(), pos_integer()) ::
          {:ok, DashboardLibraryVersion.t()} | {:error, :dashboard_library_version_not_found}
  def fetch_library_version(organization_id, mission_id, item_id, version) do
    query =
      from(library_version in DashboardLibraryVersion,
        join: item in DashboardLibraryItem,
        on: item.dashboard_library_item_id == library_version.dashboard_library_item_id,
        where:
          item.organization_id == ^organization_id and item.mission_id == ^mission_id and
            item.dashboard_library_item_id == ^item_id and library_version.version == ^version,
        select: library_version
      )

    case Repo.one(query) do
      %DashboardLibraryVersion{} = library_version -> {:ok, library_version}
      nil -> {:error, :dashboard_library_version_not_found}
    end
  end

  @spec resolve_document(Document.t()) :: Document.t()
  def resolve_document(%Document{} = document) do
    placements = Enum.map(document.placements, &resolve_placement(document, &1))
    Document.replace_placements(document, placements)
  end

  defp create_library_item_transaction(
         organization_id,
         mission_id,
         attrs,
         widget_definition,
         opts
       ) do
    item_id = Ids.new("dashboard_library_item")
    actor_id = Keyword.get(opts, :created_by)

    Repo.transaction(fn ->
      item =
        %DashboardLibraryItem{}
        |> DashboardLibraryItem.changeset(%{
          dashboard_library_item_id: item_id,
          organization_id: organization_id,
          mission_id: mission_id,
          name: attrs["name"] || attrs[:name],
          description: attrs["description"] || attrs[:description],
          latest_version: 1,
          created_by: actor_id,
          updated_by: actor_id
        })
        |> insert_or_rollback()

      %DashboardLibraryVersion{}
      |> DashboardLibraryVersion.changeset(%{
        dashboard_library_version_id: Ids.new("dashboard_library_version"),
        dashboard_library_item_id: item_id,
        version: 1,
        widget_definition: widget_definition,
        compatibility: compatibility(widget_definition),
        change_summary: attrs["change_summary"] || attrs[:change_summary] || "Initial version",
        created_by: actor_id
      })
      |> insert_or_rollback()

      item
    end)
  end

  defp add_library_version_transaction(
         organization_id,
         mission_id,
         item_id,
         widget_definition,
         opts
       ) do
    Repo.transaction(fn ->
      item = fetch_library_item_for_update(organization_id, mission_id, item_id)
      expected = Keyword.get(opts, :expected_version, item.latest_version)
      if expected != item.latest_version, do: Repo.rollback(:library_version_conflict)
      next_version = item.latest_version + 1

      %DashboardLibraryVersion{}
      |> DashboardLibraryVersion.changeset(%{
        dashboard_library_version_id: Ids.new("dashboard_library_version"),
        dashboard_library_item_id: item_id,
        version: next_version,
        widget_definition: widget_definition,
        compatibility: compatibility(widget_definition),
        change_summary: Keyword.get(opts, :change_summary, "Updated reusable widget"),
        created_by: Keyword.get(opts, :created_by)
      })
      |> insert_or_rollback()

      item
      |> DashboardLibraryItem.changeset(%{
        latest_version: next_version,
        updated_by: Keyword.get(opts, :created_by)
      })
      |> update_or_rollback()
    end)
  end

  defp fetch_library_item_for_update(organization_id, mission_id, item_id) do
    DashboardLibraryItem
    |> where(
      [item],
      item.dashboard_library_item_id == ^item_id and item.organization_id == ^organization_id and
        item.mission_id == ^mission_id and is_nil(item.retired_at)
    )
    |> lock("FOR UPDATE")
    |> Repo.one()
    |> case do
      %DashboardLibraryItem{} = item -> item
      nil -> Repo.rollback(:dashboard_library_item_not_found)
    end
  end

  defp insert_or_rollback(changeset) do
    case Repo.insert(changeset) do
      {:ok, struct} -> struct
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  defp update_or_rollback(changeset) do
    case Repo.update(changeset) do
      {:ok, struct} -> struct
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  defp validate_widget_definition(widget_definition) when is_map(widget_definition) do
    widget_def = WidgetDef.from_map(widget_definition)

    validation =
      Document.validate(%Document{
        dashboard_id: "library-validation",
        organization_id: "library-validation",
        mission_id: "library-validation",
        name: "Library validation",
        placements: [
          %Placement{
            placement_id: "library-validation-placement",
            layout: %{x: 0, y: 0, w: 12, h: 8},
            widget_def: widget_def
          }
        ]
      })

    case validation do
      %ValidationResult{valid?: true} -> {:ok, WidgetDef.to_map(widget_def)}
      %ValidationResult{} -> {:error, {:invalid_library_widget, validation.errors}}
    end
  end

  defp validate_widget_definition(_widget_definition),
    do: {:error, :library_widget_definition_must_be_an_object}

  defp compatibility(widget_definition) do
    %{
      "widget_type_id" =>
        widget_definition[:widget_type_id] || widget_definition["widget_type_id"],
      "widget_type_version" =>
        widget_definition[:widget_type_version] || widget_definition["widget_type_version"],
      "binding_source" => get_in(widget_definition, [:binding, :source])
    }
  end

  defp resolve_placement(
         document,
         %Placement{
           content_kind: :library,
           library_widget_id: item_id,
           library_version: version
         } = placement
       )
       when is_binary(item_id) and is_integer(version) do
    case fetch_library_version(
           document.organization_id,
           document.mission_id,
           item_id,
           version
         ) do
      {:ok, library_version} ->
        widget_def =
          library_version.widget_definition
          |> WidgetDef.from_map()
          |> apply_library_overrides(placement.overrides)

        %Placement{placement | widget_def: widget_def}

      {:error, :dashboard_library_version_not_found} ->
        %Placement{
          placement
          | widget_def: %WidgetDef{
              widget_type_id: "unavailable_library_reference",
              widget_type_version: 1,
              title: "Unavailable library item",
              binding: %{source: :telemetry, observables: [], overlays: []},
              options: %{}
            }
        }
    end
  end

  defp resolve_placement(_document, placement), do: placement

  defp apply_library_overrides(%WidgetDef{} = widget_def, overrides) when is_map(overrides) do
    %WidgetDef{
      widget_def
      | title: map_value(overrides, :title) || widget_def.title,
        binding: Map.merge(widget_def.binding, map_value(overrides, :binding) || %{}),
        options: Map.merge(widget_def.options, map_value(overrides, :options) || %{})
    }
  end

  defp apply_library_overrides(%WidgetDef{} = widget_def, _overrides), do: widget_def

  defp map_value(map, key), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))
end
