defmodule Cadence.Management.Settings.ConsoleSettings do
  @moduledoc """
  Console Settings (ST1) for a mission or the organization (`mission_id`
  nil). The sections come from `Cadence.Management.Settings` (its registry,
  so new domain sections show up), plus `cadence.configuration`. Each is
  shown as kind-schema fields over the section's `value` document. A section
  the console has no fields for is left out.

  Every section stores `%{"value" => map, "allow_override" => bool}` for the
  organization and `%{"value" => map | nil}` for a mission: only the fields
  it sets, the rest follow the organization (nil inherits all of them).
  Writes go through the section's own provider, which validates.
  """

  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.SettingsAccess

  alias Cadence.Management.Settings
  alias Cadence.Management.Settings.History

  @spec load(Scope.t(), binary() | nil) :: {:ok, map()} | {:error, term()}
  def load(%Scope{} = scope, mission_id) do
    with {:ok, _listed} <- Settings.list_sections(scope, mission_id) do
      sections =
        (Enum.filter(registered(), & &1.listed) ++ Enum.reject(registered(), & &1.listed))
        |> Enum.flat_map(&section(scope, mission_id, &1))

      {:ok,
       %{
         sections: sections,
         permissions:
           if(SettingsAccess.authorize(scope, :manage_settings, mission_id) == :ok,
             do: ["settings.edit"],
             else: []
           )
       }}
    end
  end

  @doc """
  Saves `values` (`%{path => value | nil}`) into a section. For a mission, a value sets that
  field for the mission and nil inherits it again (the override keeps only the fields it sets);
  for the organization, `allow_override` is a field too. `expected_version` must match the
  section's current version.
  """
  @spec save(Scope.t(), binary() | nil, binary(), map(), integer() | nil) ::
          {:ok, %{version: pos_integer(), state: :active}} | {:error, term()}
  def save(scope, mission_id, section_id, values, expected_version, opts \\ [])

  def save(%Scope{} = scope, mission_id, section_id, values, expected_version, opts)
      when is_map(values) do
    with {:ok, field_list} <- section_fields(section_id),
         :ok <- known_paths(values, field_list, mission_id),
         {:ok, snapshot} <- snapshot(scope, mission_id, section_id),
         :ok <- current_version(snapshot, expected_version),
         {:ok, _revision} <-
           write(
             scope,
             mission_id,
             section_id,
             snapshot.token,
             input(snapshot, values, mission_id),
             opts
           ) do
      {:ok, %{version: snapshot.version + 1, state: :active}}
    else
      # A concurrent save moved the section between the read and the write: the same 409 as a
      # stale expected_version, with the version it is now.
      {:error, :settings_changed} -> changed(scope, mission_id, section_id)
      other -> other
    end
  end

  def save(_scope, _mission_id, _section_id, _values, _expected, _opts),
    do: {:error, {:invalid_params, %{values: "must be an object"}}}

  defp changed(scope, mission_id, section_id) do
    case snapshot(scope, mission_id, section_id) do
      {:ok, %{version: version}} -> {:error, {:version_conflict, version}}
      _unreadable -> {:error, :settings_changed}
    end
  end

  # -- fields --------------------------------------------------------------------------------

  # The sections areas register that the console has fields for.
  defp registered, do: Enum.reject(Settings.registered_sections(), &(&1.fields == []))

  @allow_override %{
    path: "allow_override",
    label: "Missions may override",
    type: :boolean,
    unit: nil,
    enum: nil,
    range: nil,
    required: false,
    help: nil,
    visible_when: nil
  }

  defp section_fields(section_id) do
    case Enum.find(registered(), &(&1.id == section_id)) do
      nil -> {:error, :unknown_settings_section}
      section -> {:ok, section.fields}
    end
  end

  # -- read ----------------------------------------------------------------------------------

  # A section whose provider can't be read is left out (Settings logs the failure), not a 500.
  defp section(scope, mission_id, %{id: id} = section) do
    case snapshot(scope, mission_id, id) do
      {:ok, snapshot} -> [section_view(scope, mission_id, section, snapshot)]
      {:error, _reason} -> []
    end
  end

  defp section_view(scope, mission_id, %{id: id} = section, snapshot) do
    effective = snapshot.effective || %{}
    inherited = snapshot.organization_default || %{}
    set_here = if snapshot.source == "overridden", do: snapshot.saved || %{}, else: %{}

    fields =
      Enum.map(section.fields, fn field ->
        Map.merge(field, %{
          value: effective[field.path],
          source: source(mission_id, Map.has_key?(set_here, field.path)),
          inherited_value: if(mission_id, do: inherited[field.path])
        })
      end)

    fields =
      if is_nil(mission_id),
        do:
          fields ++
            [
              Map.merge(@allow_override, %{
                value: snapshot.allow_override,
                source: "organization",
                inherited_value: nil
              })
            ],
        else: fields

    %{
      key: id,
      title: section.title,
      purpose: section.description,
      fields: governed(scope, mission_id, section, fields, snapshot),
      locked: mission_id != nil and snapshot.source == "enforced",
      version: version(scope.organization_id, mission_id, id, snapshot)
    }
  end

  # #233: a section may say what THIS viewer may change per field (the approval setting's
  # allowed_values, can_inherit); other fields carry no field-level limit.
  defp governed(_scope, _mission_id, %{field_flags: nil}, fields, _snapshot), do: fields

  defp governed(scope, mission_id, %{field_flags: flags}, fields, snapshot),
    do: Enum.map(fields, &Map.merge(&1, flags.(scope, mission_id, &1.path, snapshot)))

  # Per field: a mission's field is its own only when its override sets that path.
  defp source(nil, _set_here?), do: "organization"
  defp source(_mission, true), do: "mission"
  defp source(_mission, false), do: "organization"

  defp version(_organization_id, _mission_id, _id, %{version: 0}), do: nil

  defp version(organization_id, mission_id, id, snapshot) do
    case History.list(organization_id, mission_id, id) do
      [latest | _] ->
        %{version: snapshot.version, at: latest.saved_at, actor: %{name: latest.actor}}

      [] ->
        %{version: snapshot.version, at: nil, actor: nil}
    end
  end

  # -- write ---------------------------------------------------------------------------------

  # An unlisted section is read and written through its own provider; a listed one through
  # `Settings`, which also reads its history.
  defp snapshot(scope, mission_id, section_id) do
    case Enum.find(registered(), &(&1.id == section_id)) do
      %{listed: false, provider: provider} ->
        with :ok <- SettingsAccess.authorize(scope, :read_settings, mission_id),
             do: {:ok, provider.settings_snapshot(scope.organization_id, mission_id)}

      _listed ->
        listed_snapshot(scope, mission_id, section_id)
    end
  end

  defp listed_snapshot(scope, mission_id, section_id) do
    with {:ok, %{settings: settings}} <- Settings.load(scope, mission_id, section_id) do
      if is_map(settings), do: {:ok, settings}, else: {:error, :settings_unavailable}
    end
  end

  defp write(scope, mission_id, section_id, token, input, opts) do
    case Enum.find(registered(), &(&1.id == section_id)) do
      %{listed: false, provider: provider} ->
        provider.save(scope, mission_id, token, input)

      _listed ->
        Settings.save(scope, mission_id, section_id, token, input, opts)
    end
  end

  defp known_paths(values, field_list, mission_id) do
    allowed =
      Enum.map(field_list, & &1.path) ++ if(is_nil(mission_id), do: ["allow_override"], else: [])

    case Map.keys(values) -- allowed do
      [] ->
        :ok

      unknown ->
        {:error, {:invalid_params, Map.new(unknown, &{&1, "is not a field of this section"})}}
    end
  end

  defp current_version(_snapshot, nil), do: :ok
  defp current_version(%{version: version}, version), do: :ok
  defp current_version(%{version: version}, _expected), do: {:error, {:version_conflict, version}}

  # The organization keeps every field (nil is rejected by the provider); a mission stores only
  # the fields it sets (nil removes one), and clears its override when none is left.
  defp input(snapshot, values, nil) do
    value =
      Map.merge(snapshot.saved || snapshot.effective || %{}, Map.delete(values, "allow_override"))

    %{
      "value" => value,
      "allow_override" => Map.get(values, "allow_override", snapshot.allow_override)
    }
  end

  defp input(snapshot, values, _mission) do
    set =
      (snapshot.saved || %{})
      |> Map.merge(values)
      |> Map.reject(fn {_path, value} -> is_nil(value) end)

    if set == %{}, do: %{"value" => nil}, else: %{"value" => set}
  end
end
