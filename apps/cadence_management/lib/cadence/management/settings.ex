defmodule Cadence.Management.Settings do
  @moduledoc "Settings composition; registered domain owners validate and save their values."
  require Logger
  alias Cadence.Boundary.Modules
  alias Cadence.Management.Applications.{ApplicationInstallations, Registry}
  alias Cadence.Management.Applications.Contracts.SettingsSectionDefinition
  alias Cadence.Management.Settings.{ConsoleSettings, History}
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.SettingsAccess

  def load(scope, mission_id, section_id) do
    with :ok <- SettingsAccess.authorize(scope, :read_settings, mission_id),
         sections = sections(scope.organization_id, mission_id),
         {:ok, selected} <- select(sections, section_id) do
      {:ok,
       %{
         section_id: section_id,
         sections: Enum.map(sections, &Map.delete(&1, :provider)),
         can_edit: SettingsAccess.authorize(scope, :manage_settings, mission_id) == :ok,
         settings: read_section(selected.provider, scope.organization_id, mission_id),
         history: History.list(scope.organization_id, mission_id, section_id)
       }}
    end
  end

  # `opts` reach a provider that takes them (the approval setting's acknowledged suspensions,
  # #499); every other provider saves with four arguments.
  def save(scope, mission_id, section_id, token, input, opts \\ []) do
    with :ok <- SettingsAccess.authorize(scope, :manage_settings, mission_id),
         {:ok, selected} <- select(sections(scope.organization_id, mission_id), section_id) do
      save_section(selected.provider, scope, mission_id, token, input, opts)
    end
  end

  defp read_section(provider, organization_id, mission_id) do
    provider.settings_snapshot(organization_id, mission_id)
  rescue
    exception ->
      Logger.error(
        "Settings provider #{inspect(provider)} read failed: #{inspect(exception.__struct__)}"
      )

      nil
  end

  defp save_section(provider, scope, mission_id, token, input, opts) do
    if Modules.exports?(provider, :save, 5),
      do: provider.save(scope, mission_id, token, input, opts),
      else: provider.save(scope, mission_id, token, input)
  rescue
    exception ->
      Logger.error(
        "Settings provider #{inspect(provider)} write unconfirmed: #{inspect(exception.__struct__)}"
      )

      {:error, :settings_write_unconfirmed}
  end

  defp select(sections, section_id) do
    case Enum.filter(sections, &(&1.id == section_id)) do
      [section] -> {:ok, section}
      _ -> {:error, :unknown_settings_section}
    end
  end

  @doc """
  The sections areas register (`:settings_sections`, in that order), listed or not. Each is a
  `Cadence.Management.Applications.Contracts.SettingsSectionDefinition`.
  """
  @spec registered_sections() :: [SettingsSectionDefinition.t()]
  def registered_sections do
    for source <- Application.get_env(:cadence_management, :settings_sections, []),
        section <- source.settings_sections(),
        do: section
  end

  @doc "The sections a member may see for a mission or the organization (authorization: read)."
  @spec list_sections(Scope.t(), binary() | nil) :: {:ok, [map()]} | {:error, term()}
  def list_sections(scope, mission_id) do
    with :ok <- SettingsAccess.authorize(scope, :read_settings, mission_id),
         do: {:ok, sections(scope.organization_id, mission_id)}
  end

  defp sections(organization_id, mission_id) do
    scope = if is_nil(mission_id), do: :organization, else: :mission
    installed = ApplicationInstallations.settings_application_keys(organization_id, mission_id)

    areas =
      for section <- registered_sections(), section.listed do
        %{
          id: section.id,
          slot: "settings.section",
          version: 1,
          title: section.title,
          description: section.description,
          provider: section.provider,
          scopes: Enum.map(section.scopes, &to_string/1),
          owner: %{kind: "cadence", label: "Cadence"}
        }
      end

    applications =
      for definition <- Registry.available(),
          definition.application_key in installed,
          section <- definition.settings_sections,
          scope in section.scopes do
        %{
          id: section.id,
          slot: "settings.section",
          version: 1,
          title: section.title,
          provider: section.provider,
          description: section.description,
          scopes: Enum.map(section.scopes, &to_string/1),
          owner: %{
            kind: "application",
            applicationKey: definition.application_key,
            label: section.title
          }
        }
      end

    admitted =
      applications
      |> Enum.reject(&String.starts_with?(&1.id, "cadence."))
      |> Enum.group_by(& &1.id)
      |> Enum.flat_map(fn {_id, entries} -> if length(entries) == 1, do: entries, else: [] end)
      |> Enum.sort_by(& &1.id)
      |> Enum.take(64)

    areas ++ admitted
  end

  @doc "Every section a console member may see for a mission or the organization, with its values."
  @spec console_view(Scope.t(), binary() | nil) ::
          {:ok, map()} | {:error, term()}
  def console_view(scope, mission_id), do: ConsoleSettings.load(scope, mission_id)

  @doc "Saves one section from the console (`ConsoleSettings.save/6`)."
  @spec save_console_section(
          Scope.t(),
          binary() | nil,
          binary(),
          map(),
          integer() | nil,
          keyword()
        ) :: {:ok, map()} | {:error, term()}
  def save_console_section(scope, mission_id, section_id, values, expected_version, opts \\ []),
    do: ConsoleSettings.save(scope, mission_id, section_id, values, expected_version, opts)
end
