defmodule Cadence.Management.Applications.Contracts.SettingsSectionDefinition do
  @moduledoc """
  A settings section, contributed by an application definition or registered by an area
  (`Cadence.Management.Applications.Contracts.SettingsSectionSource`).

  The optional fields are for an area's own section: `fields` are the console's kind-schema fields
  over the section's `value` document (a section with none is not shown in the console's Settings
  view; build them with `field/4`, `enum_field/4` and `ratio_field/3`), `field_flags` is
  `(scope, mission_id, path, snapshot -> map)` for what the viewer may change per field, and
  `listed: false` keeps the section out of the Settings section list (the console view still
  reads and writes it through its provider).
  """
  @enforce_keys [:id, :title, :description, :scopes, :provider]
  defstruct [
    :id,
    :title,
    :description,
    :scopes,
    :provider,
    fields: [],
    field_flags: nil,
    listed: true
  ]

  @type t :: %__MODULE__{
          id: binary(),
          title: binary(),
          description: binary(),
          scopes: [:organization | :mission],
          provider: module(),
          fields: [map()],
          field_flags: (term(), binary() | nil, binary(), map() -> map()) | nil,
          listed: boolean()
        }

  @doc "A console field over the section's value document."
  @spec field(binary(), binary(), atom(), keyword()) :: map()
  def field(path, label, type, opts \\ []) do
    %{
      path: path,
      label: label,
      type: type,
      unit: Keyword.get(opts, :unit),
      enum: Keyword.get(opts, :enum),
      range: Keyword.get(opts, :range),
      required: false,
      help: Keyword.get(opts, :help),
      visible_when: nil
    }
  end

  @doc "An enum field; `options` are `{value, label}` pairs."
  @spec enum_field(binary(), binary(), [{binary(), binary()}], keyword()) :: map()
  def enum_field(path, label, options, opts \\ []),
    do:
      field(path, label, :enum,
        enum: Enum.map(options, fn {value, text} -> %{value: value, label: text} end),
        help: Keyword.get(opts, :help)
      )

  @doc "A share between 0 and 1: the console shows and accepts percentages (unit \"ratio\")."
  @spec ratio_field(binary(), binary(), keyword()) :: map()
  def ratio_field(path, label, opts \\ []),
    do:
      field(
        path,
        label,
        :number,
        opts |> Keyword.put(:range, %{min: 0, max: 1}) |> Keyword.put(:unit, "ratio")
      )

  def validate(%__MODULE__{} = section) do
    if text?(section.id, 128) and Regex.match?(~r/^[a-z][a-z0-9._-]*$/, section.id) and
         is_atom(section.provider) and not is_nil(section.provider) and
         text?(section.title, 80) and text?(section.description, 400) and
         valid_scopes?(section.scopes),
       do: :ok,
       else: {:error, :invalid_settings_section}
  end

  def validate(_), do: {:error, :invalid_settings_section}

  defp valid_scopes?(scopes) when is_list(scopes) do
    length(scopes) in 1..2 and Enum.all?(scopes, &(&1 in [:organization, :mission])) and
      Enum.uniq(scopes) == scopes
  end

  defp valid_scopes?(_), do: false

  defp text?(value, max),
    do: is_binary(value) and byte_size(value) in 1..max and String.trim(value) != ""
end
