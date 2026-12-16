defmodule Cadence.GroundNetwork.Comms.ConfigKinds.TransportSchema do
  @moduledoc """
  The console's edit fields and change wording for the `transport` kind: name and kind, the transport
  kind's own configuration fields (today `tcp_socket`) under `configuration.*`, addressing the
  stored, normalized configuration document (e.g. `configuration.framing.mode`), and the listener
  choice. `label/2` words the listener choice of a changed transport (before, after and the reset
  note).
  """

  import Cadence.Platform.Params, only: [empty_string_to_nil: 1]

  alias Cadence.GroundNetwork.Comms
  alias Cadence.GroundNetwork.Comms.Contracts.ListenerChoice
  alias Cadence.Platform.ConfigFields, as: F

  # Definition field names mapped to the paths of the stored (normalized)
  # configuration document, so prefill, staged changes and conflict checks all
  # address the same keys.
  @config_keys %{
    tcp_mode: "mode",
    framing_mode: "framing.mode",
    frame_size: "framing.fixed_message_bytes",
    reconnect_policy: "reconnect.policy",
    tls_enabled: "tls.enabled"
  }

  # Stored as a boolean even though the legacy form renders it as a select.
  @boolean_fields [:tls_enabled]

  @doc "The fields."
  @spec fields(binary(), binary()) :: {:ok, [map()]}
  def fields(_organization_id, _mission_id) do
    {:ok,
     [
       F.schema_field("display_name", "Name", :string,
         required: true,
         range: %{min: 1, max: 200}
       ),
       F.schema_field("transport_kind", "Kind", :enum,
         required: true,
         default: "tcp_socket",
         enum:
           Enum.map(Comms.transport_kind_definitions(), &%{value: &1.form_value, label: &1.label})
       )
     ] ++ configuration_fields() ++ [listener_field()]}
  end

  defp configuration_fields do
    Comms.transport_kind_definitions()
    |> Enum.flat_map(fn definition ->
      definition.configuration.sections
      |> Enum.flat_map(& &1.fields)
      |> Enum.map(&configuration_field(&1, definition.form_value))
    end)
  end

  defp listener_field do
    F.schema_field(ListenerChoice.path(), "Listener", :enum,
      default: "own",
      enum: enum(ListenerChoice.options()),
      visible_when: %{
        all: [
          %{path: "configuration.mode", equals: "listen"},
          %{path: "configuration.direction_capability", equals: "inbound"}
        ]
      }
    )
  end

  defp configuration_field(definition_field, transport_kind) do
    key = Map.get(@config_keys, definition_field.field, to_string(definition_field.field))

    boolean? = definition_field.field in @boolean_fields
    type = if boolean?, do: :boolean, else: type(definition_field.type)

    F.schema_field("configuration." <> key, definition_field.label, type,
      required: definition_field.required,
      default:
        if(boolean?,
          do: definition_field.default == "true",
          else: empty_string_to_nil(definition_field.default)
        ),
      enum: if(boolean?, do: nil, else: enum(definition_field.options)),
      range: range(definition_field.min, definition_field.max),
      help: definition_field.help,
      visible_when: visible_when(definition_field.visible_when, transport_kind)
    )
  end

  defp visible_when(nil, transport_kind),
    do: %{path: "transport_kind", equals: transport_kind}

  defp visible_when(%{field: field, equals: value}, _transport_kind),
    do: %{path: "configuration." <> Map.get(@config_keys, field, to_string(field)), equals: value}

  defp type(:select), do: :enum
  defp type(:number), do: :integer
  defp type(:checkbox), do: :boolean
  defp type(_text), do: :string

  defp enum([]), do: nil

  defp enum(options),
    do: Enum.map(options, fn {label, value} -> %{value: value, label: label} end)

  defp range(nil, nil), do: nil
  defp range(min, max), do: %{min: min, max: max}

  @doc "Words the listener choice of a changed transport; other kinds' fields are left as they are."
  @spec label(map(), [map()]) :: [map()]
  def label(%{kind: "transport"} = item, fields) do
    action = Map.get(item, :action, Map.get(item, :op))

    reset? =
      Enum.any?(fields, fn
        %{path: "configuration.mode", after: mode} ->
          mode in ["connect", :connect]

        %{path: "configuration.direction_capability", after: direction} ->
          direction in ["outbound", "bidirectional", :outbound, :bidirectional]

        _other ->
          false
      end)

    path = ListenerChoice.path()

    Enum.map(fields, fn
      %{path: ^path, before: before, after: later} = entry ->
        entry
        |> Map.put(:before_label, listener_word(before, action in ["create", :create]))
        |> Map.put(:after_label, listener_word(later, action in ["delete", :delete]))
        |> listener_reset_note(reset?)

      entry ->
        entry
    end)
  end

  def label(_item, fields), do: fields

  defp listener_reset_note(%{before: "shared", after: value} = field, true)
       when value in [nil, "own"],
       do: Map.put(field, :note, ListenerChoice.reset_reason())

  defp listener_reset_note(field, _reset?), do: field

  defp listener_word(nil, true), do: nil

  defp listener_word(value, _absent?) do
    Enum.find_value(ListenerChoice.options(), fn {label, option} ->
      if option == (value || "own"), do: label
    end)
  end
end
