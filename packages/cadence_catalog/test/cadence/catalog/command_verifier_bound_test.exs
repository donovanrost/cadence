defmodule Cadence.Catalog.CommandVerifierBoundTest do
  @moduledoc """
  QA-12701 (R130): a command has at most `Validator.max_command_verifiers/0` verifiers, whichever
  importer read it, so the console reads a command's verifiers whole. The refusal names the command.
  """
  use ExUnit.Case, async: true

  alias Cadence.Catalog.Importers.CadenceYamlDatabase
  alias Cadence.Catalog.MissionModel.{Declaration, Validator}
  alias Cadence.Catalog.Source

  @max Validator.max_command_verifiers()

  defp source(count) do
    verifiers =
      Enum.map_join(1..count, "\n", fn i ->
        """
              - name: Verifier #{i}
                phase: completion
                timeout_ms: 1000
                success_criteria:
                  criteria_type: comparison
                  subject_ref: transport:completed
                  comparison: equal
                  value: true
        """
        |> String.trim_trailing()
      end)

    Source.new(%{
      artifact_id: "verifier-bound-database",
      organization_id: "org-alpha",
      mission_id: "mission-alpha",
      catalog_family: :combined,
      artifact_name: "verifier.yaml",
      format_key: "cadence_yaml",
      media_type: "application/yaml",
      source_artifact: """
      version: "1.0.0"
      commands:
        - name: SET_MODE
          apid: 77
          opcode: 3
          verifiers:
      #{verifiers}
      """
    })
  end

  test "the YAML importer takes the bound and refuses one more, naming the command" do
    assert :ok = CadenceYamlDatabase.validate(source(@max))

    assert {:error, {:validation_error, reason}} = CadenceYamlDatabase.validate(source(@max + 1))
    assert reason == "Command 'SET_MODE' has #{@max + 1} verifiers; at most #{@max}"
  end

  test "the declaration validator refuses a command past the bound, whichever importer made it" do
    assert [] = limit_diagnostics(declarations("/Sys/SET_MODE", @max))

    assert [diagnostic] = limit_diagnostics(declarations("/Sys/SET_MODE", @max + 1))
    assert diagnostic.message =~ "/Sys/SET_MODE has #{@max + 1} verifiers; at most #{@max}"
    assert [] = limit_diagnostics(declarations("/Sys/A", @max) ++ declarations("/Sys/B", @max))
  end

  defp declarations(command_path, count) do
    for i <- 0..(count - 1) do
      %Declaration{
        semantic_id: "semantic:command_verifier:#{command_path}:#{i}",
        kind: :command_verifier,
        name: "#{i}",
        qualified_name: "#{command_path}/verifiers/#{i}",
        space_system_path: "/Sys"
      }
    end
  end

  defp limit_diagnostics(list) do
    list
    |> Map.new(&{&1.semantic_id, &1})
    |> Validator.validate()
    |> Enum.filter(&(&1.code == "MM_COMMAND_VERIFIER_LIMIT"))
  end
end
