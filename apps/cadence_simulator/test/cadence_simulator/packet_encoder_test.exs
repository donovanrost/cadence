defmodule CadenceSimulator.PacketEncoderTest do
  use CadenceSimulator.Case, async: true

  alias Cadence.Telemetry.Storage.Extractor
  alias CadenceSimulator.{CatalogDatabase, PacketEncoder}
  alias CCSDS.SpacePacket.Codec

  @definitions """
  version: "1.0.0"
  packets:
    - name: FIRST
      apid: 1
      items:
        - name: count
          bit_offset: 0
          bit_size: 8
          data_type: uint
          endianness: big

    - name: SECOND
      apid: 2
      items:
        - name: mode
          bit_offset: 0
          bit_size: 8
          data_type: uint
          endianness: big
          conversion:
            type: state_table
            states:
              0: "SAFE"
              1: "NOMINAL"

    - name: SPARSE
      apid: 3
      items:
        - name: lead
          bit_offset: 0
          bit_size: 8
          data_type: uint
          endianness: big

        - name: tail
          bit_offset: 16
          bit_size: 8
          data_type: uint
          endianness: big
  """

  @flags """
  version: "1.0.0"
  packets:
    - name: FLAGS
      apid: 9
      description: "Packed flags"
      items:
        - name: first
          bit_offset: 0
          bit_size: 1
          data_type: bool
          description: "First flag"
        - name: second
          bit_offset: 1
          bit_size: 1
          data_type: bool
          description: "Second flag"
        - name: count
          bit_offset: 8
          bit_size: 8
          data_type: uint
          description: "A neighbour byte"
        - name: late
          bit_offset: 20
          bit_size: 1
          data_type: bool
          description: "A flag in the middle of a byte"
        - name: tail
          bit_offset: 24
          bit_size: 1
          data_type: bool
          description: "A byte-aligned flag"
  """

  # CatalogDatabase (the importer's own validation and field definitions) -> PacketEncoder -> the
  # Cadence extractor: what the simulator encodes is what the platform decodes, bit for bit.
  defp round_trip(values) do
    {:ok, database, document} =
      CatalogDatabase.load_yaml_with_document(@flags, %{artifact_name: "flags.yaml"})

    {:ok, encoder} = PacketEncoder.from_document(document)

    {:ok, [{"FLAGS", binary}]} =
      PacketEncoder.encode_with_sequence(encoder, "SIM-1", values, fn _apid -> 0 end)

    {:ok, packet} = Codec.decode(binary)
    definition = Enum.find(database.packet_definitions, &(&1.packet_name == "FLAGS"))
    {:ok, extracted} = Extractor.extract(packet.data, definition)
    {packet.data, Map.new(extracted, fn {field, value} -> {field.name, value} end)}
  end

  test "packed bool flags land at their own bit, keep their neighbours, and decode as encoded" do
    for {first, second} <- [{false, true}, {true, false}, {true, true}, {false, false}] do
      values = %{
        "FLAGS.first" => first,
        "FLAGS.second" => second,
        "FLAGS.count" => 0xA5,
        "FLAGS.late" => true,
        "FLAGS.tail" => true
      }

      {data, decoded} = round_trip(values)

      assert %{
               "first" => ^first,
               "second" => ^second,
               "count" => 0xA5,
               "late" => true,
               "tail" => true
             } =
               decoded

      # The neighbour byte is untouched by the flags; the flags sit at bits 0, 1, 20 and 24.
      assert <<_flags::2, _pad::6, 0xA5, 0::4, 1::1, 0::3, 1::1, 0::7>> = data
    end
  end

  test "an unset flag clears its own bit only, and an absent one leaves zero" do
    {data, decoded} = round_trip(%{"FLAGS.first" => false, "FLAGS.second" => true})
    assert <<0::1, 1::1, 0::6, 0, 0, 0::1, 0::7>> = data
    assert %{"first" => false, "second" => true, "late" => false, "tail" => false} = decoded
  end

  test "a bool wider than one bit is refused at load, naming the field" do
    wide = """
    version: "1.0.0"
    packets:
      - name: BAD
        apid: 8
        items:
          - name: flag
            bit_offset: 0
            bit_size: 8
            data_type: bool
    """

    assert {:error, {:bool_requires_one_bit, "BAD.flag", 8}} = PacketEncoder.load_string(wide)
  end

  test "encode_with_sequence emits only active packets in yaml order" do
    {:ok, encoder} = PacketEncoder.load_string(@definitions)

    {:ok, packets} =
      PacketEncoder.encode_with_sequence(
        encoder,
        "SIM-1",
        %{
          "SECOND.mode" => "NOMINAL",
          "FIRST.count" => 7
        },
        fn _apid -> 0 end
      )

    assert PacketEncoder.packet_names(encoder) == ["FIRST", "SECOND", "SPARSE"]
    assert Enum.map(packets, &elem(&1, 0)) == ["FIRST", "SECOND"]

    assert Enum.all?(packets, fn {_name, binary} ->
             is_binary(binary) and byte_size(binary) > 0
           end)

    [{"FIRST", first}, {"SECOND", second}] = packets
    assert {:ok, first_packet} = Codec.decode(first)
    assert {:ok, second_packet} = Codec.decode(second)
    assert first_packet.packet_type == :telemetry
    assert first_packet.apid == 1
    assert first_packet.sequence_count == 0
    assert first_packet.data == <<7>>
    assert second_packet.apid == 2
    assert second_packet.data == <<1>>
  end

  test "encode_packet_values_with_sequence emits the same packets without rescanning flat values" do
    {:ok, encoder} = PacketEncoder.load_string(@definitions)

    {:ok, packets_from_values} =
      PacketEncoder.encode_with_sequence(
        encoder,
        "SIM-1",
        %{
          "SECOND.mode" => "NOMINAL",
          "FIRST.count" => 7
        },
        fn _apid -> 0 end
      )

    {:ok, packets_from_packet_values} =
      PacketEncoder.encode_packet_values_with_sequence(
        encoder,
        "SIM-1",
        [
          {"FIRST", [7]},
          {"SECOND", ["NOMINAL"]}
        ],
        fn _apid -> 0 end
      )

    assert packets_from_packet_values == packets_from_values
  end

  test "encode_with_sequence ignores unknown values instead of emitting empty packets" do
    {:ok, encoder} = PacketEncoder.load_string(@definitions)

    assert PacketEncoder.encode_with_sequence(
             encoder,
             "SIM-1",
             %{"UNKNOWN.value" => 1},
             fn _apid -> 0 end
           ) == {:ok, []}
  end

  test "encode_with_sequence preserves zero-filled gaps and missing fields" do
    {:ok, encoder} = PacketEncoder.load_string(@definitions)

    {:ok, [{"SPARSE", packet}]} =
      PacketEncoder.encode_with_sequence(
        encoder,
        "SIM-1",
        %{"SPARSE.tail" => 5},
        fn _apid -> 0 end
      )

    assert binary_part(packet, 6, 3) == <<0, 0, 5>>
  end
end
