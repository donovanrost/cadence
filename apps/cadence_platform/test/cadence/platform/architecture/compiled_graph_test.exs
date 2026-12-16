defmodule Cadence.Platform.Architecture.CompiledGraphTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.CompiledGraph

  @tag :tmp_dir
  test "real project compilation preserves cross-project references and rejects stale source", %{
    tmp_dir: root
  } do
    platform = Path.join(root, "apps/cadence_platform")
    data = Path.join(root, "apps/cadence_mission_runtime")
    management = Path.join(root, "apps/cadence_models")
    control = Path.join(root, "apps/cadence_fleet")
    reads = Path.join(root, "apps/cadence_workspace")
    domain = Path.join(root, "apps/cadence")
    web = Path.join(root, "apps/cadence_web")

    for directory <- [platform, data, management, control, reads, domain, web],
        do: File.mkdir_p!(Path.join(directory, "lib"))

    File.write!(Path.join(platform, "mix.exs"), """
    defmodule PlatformFixture.MixProject do
      use Mix.Project
      def project, do: [app: :cadence_platform, version: "0.1.0"]
    end
    """)

    File.write!(Path.join(data, "mix.exs"), """
    defmodule DataFixture.MixProject do
      use Mix.Project

      def project,
        do: [
          app: :cadence_mission_runtime,
          version: "0.1.0",
          deps: [{:cadence_platform, path: "../cadence_platform"}]
        ]
    end
    """)

    File.write!(Path.join(management, "mix.exs"), """
    defmodule ManagementFixture.MixProject do
      use Mix.Project

      def project,
        do: [
          app: :cadence_models,
          version: "0.1.0",
          deps: [{:cadence_platform, path: "../cadence_platform"}]
        ]
    end
    """)

    File.write!(Path.join(control, "mix.exs"), """
    defmodule ControlFixture.MixProject do
      use Mix.Project

      def project,
        do: [
          app: :cadence_fleet,
          version: "0.1.0",
          deps: [
            {:cadence_platform, path: "../cadence_platform"},
            {:cadence_mission_runtime, path: "../cadence_mission_runtime"},
            {:cadence_models, path: "../cadence_models"}
          ]
        ]
    end
    """)

    File.write!(Path.join(reads, "mix.exs"), """
    defmodule ReadsFixture.MixProject do
      use Mix.Project

      def project,
        do: [
          app: :cadence_workspace,
          version: "0.1.0",
          deps: [{:cadence_fleet, path: "../cadence_fleet"}]
        ]
    end
    """)

    File.write!(Path.join(domain, "mix.exs"), """
    defmodule DomainFixture.MixProject do
      use Mix.Project

      def project,
        do: [
          app: :cadence,
          version: "0.1.0",
          deps: [
            {:cadence_workspace, path: "../cadence_workspace"}
          ]
        ]
    end
    """)

    File.write!(Path.join(web, "mix.exs"), """
    defmodule WebFixture.MixProject do
      use Mix.Project
      def project, do: [app: :cadence_web, version: "0.1.0", deps: [{:cadence, path: "../cadence"}]]
    end
    """)

    File.write!(
      Path.join(platform, "lib/platform_fixture.ex"),
      "defmodule PlatformFixture do\n  def read, do: :ok\nend\n"
    )

    File.write!(
      Path.join(data, "lib/data_fixture.ex"),
      "defmodule DataFixture do\n  def read, do: PlatformFixture.read()\nend\n"
    )

    File.write!(
      Path.join(management, "lib/management_fixture.ex"),
      "defmodule ManagementFixture do\n  def read, do: PlatformFixture.read()\nend\n"
    )

    File.write!(
      Path.join(control, "lib/control_fixture.ex"),
      "defmodule ControlFixture do\n  def read, do: {DataFixture.read(), ManagementFixture.read()}\nend\n"
    )

    File.write!(
      Path.join(reads, "lib/reads_fixture.ex"),
      "defmodule ReadsFixture do\n  def read, do: ControlFixture.read()\nend\n"
    )

    domain_source = Path.join(domain, "lib/domain_fixture.ex")

    File.write!(
      domain_source,
      "defmodule DomainFixture do\n  def read, do: ReadsFixture.read()\nend\n"
    )

    File.write!(
      Path.join(web, "lib/web_fixture.ex"),
      "defmodule WebFixture do\n  def read, do: DomainFixture.read()\nend\n"
    )

    {output, status} =
      System.cmd("mix", ["compile", "--warnings-as-errors"],
        cd: web,
        env: [
          {"MIX_ENV", "test"},
          {"MIX_TARGET", "host"},
          {"MIX_BUILD_PATH", nil},
          {"MIX_BUILD_ROOT", nil}
        ],
        stderr_to_stdout: true
      )

    assert status == 0, output
    build = Path.join(web, "_build/test")
    graph = CompiledGraph.load!(root, build)

    assert graph == %{
             "lib/platform_fixture.ex" => %{},
             "lib/data_fixture.ex" => %{"lib/platform_fixture.ex" => "runtime"},
             "lib/management_fixture.ex" => %{"lib/platform_fixture.ex" => "runtime"},
             "lib/control_fixture.ex" => %{
               "lib/data_fixture.ex" => "runtime",
               "lib/management_fixture.ex" => "runtime"
             },
             "lib/reads_fixture.ex" => %{"lib/control_fixture.ex" => "runtime"},
             "lib/domain_fixture.ex" => %{"lib/reads_fixture.ex" => "runtime"},
             "lib/web_fixture.ex" => %{"lib/domain_fixture.ex" => "runtime"}
           }

    assert CompiledGraph.validate_prepared!(graph, graph) == graph

    assert {^graph,
            %{
              "lib/platform_fixture.ex" => "PlatformFixture",
              "lib/data_fixture.ex" => "DataFixture",
              "lib/management_fixture.ex" => "ManagementFixture",
              "lib/control_fixture.ex" => "ControlFixture",
              "lib/reads_fixture.ex" => "ReadsFixture",
              "lib/domain_fixture.ex" => "DomainFixture",
              "lib/web_fixture.ex" => "WebFixture"
            }} =
             CompiledGraph.load_with_modules!(root, build)

    File.write!(domain_source, "defmodule DomainFixture do\n  def read, do: :changed\nend\n")

    assert_raise ArgumentError, ~r/source changed since compilation/, fn ->
      CompiledGraph.load!(root, build)
    end

    File.write!(
      domain_source,
      "defmodule DomainFixture do\n  def read, do: ReadsFixture.read()\nend\n"
    )

    File.write!(Path.join(web, "lib/added.ex"), "defmodule Added do\nend\n")
    # Coverage validation runs for each project before its bytes are accepted.
    assert_raise ArgumentError, ~r/does not cover its current production sources/, fn ->
      CompiledGraph.load!(root, build)
    end
  end

  test "one module index preserves cross-project edges, all file references and label precedence" do
    entries = [
      entry("lib/cadence/one.ex", [Example.One, Example.Other],
        runtime: [Example.Two, Example.One, Example.External],
        export: [Example.Three],
        compile: [Example.Two]
      ),
      entry("lib/cadence/two.ex", [Example.Two]),
      entry("lib/cadence_web/three.ex", [Example.Three], runtime: [Example.One])
    ]

    assert CompiledGraph.from_entries!(entries) == %{
             "lib/cadence/one.ex" => %{
               "lib/cadence/two.ex" => "compile",
               "lib/cadence_web/three.ex" => "export"
             },
             "lib/cadence/two.ex" => %{},
             "lib/cadence_web/three.ex" => %{"lib/cadence/one.ex" => "runtime"}
           }
  end

  test "empty inventories, path collisions and modules with two owners fail closed" do
    assert_raise ArgumentError, ~r/no production sources/, fn ->
      CompiledGraph.from_entries!([])
    end

    first = entry("lib/one.ex", [Example.One])

    assert_raise ArgumentError, ~r/duplicate production source/, fn ->
      CompiledGraph.from_entries!([first, first])
    end

    assert_raise ArgumentError, ~r/multiple production owners/, fn ->
      CompiledGraph.from_entries!([first, entry("lib/two.ex", [Example.One])])
    end
  end

  test "prepared graphs cannot omit sources, remove edges, change labels or introduce outside paths" do
    current = %{
      "lib/cadence/one.ex" => %{"lib/cadence_web/two.ex" => "runtime"},
      "lib/cadence_web/two.ex" => %{}
    }

    for candidate <- [
          nil,
          [],
          %{},
          %{"unrelated.ex" => %{}},
          Map.delete(current, "lib/cadence_web/two.ex"),
          Map.put(current, "lib/cadence/one.ex", []),
          Map.put(current, "lib/cadence/one.ex", %{}),
          Map.put(current, "lib/cadence/one.ex", %{"lib/cadence_web/two.ex" => "compile"}),
          Map.put(current, "lib/cadence/one.ex", %{"lib/cadence_web/two.ex" => "unknown"}),
          Map.put(current, "lib/cadence/one.ex", %{"../../outside.ex" => "runtime"})
        ] do
      assert_raise ArgumentError, fn -> CompiledGraph.validate_prepared!(candidate, current) end
    end

    assert_raise ArgumentError, fn -> CompiledGraph.validate_prepared!(%{}, %{}) end
  end

  @tag :tmp_dir
  test "compiler content digests reject stale source bytes and missing or unknown formats", %{
    tmp_dir: directory
  } do
    file = Path.join(directory, "source.ex")
    content = "defmodule DigestFixture do\nend\n"
    File.write!(file, content)

    for algorithm <- [:blake2b, :blake2s, :md5] do
      entry = %{file: file, digest: :crypto.hash(algorithm, content)}
      assert CompiledGraph.assert_current!(entry) == nil
      File.write!(file, content <> "# changed\n")

      assert_raise ArgumentError, ~r/source changed since compilation/, fn ->
        CompiledGraph.assert_current!(entry)
      end

      File.write!(file, content)
    end

    for digest <- [nil, "unknown"] do
      assert_raise ArgumentError, ~r/missing or unsupported/, fn ->
        CompiledGraph.assert_current!(%{file: file, digest: digest})
      end
    end
  end

  @tag :tmp_dir
  test "absent compile manifests cannot become a clean graph", %{tmp_dir: directory} do
    source = Path.join(directory, "apps/cadence/lib/one.ex")
    File.mkdir_p!(Path.dirname(source))
    File.write!(source, "defmodule One do\nend\n")
    # The projects are the apps under apps/ that have a mix.exs.
    File.write!(
      Path.join(directory, "apps/cadence/mix.exs"),
      "def project, do: [app: :cadence]\n"
    )

    assert_raise ArgumentError, ~r/does not cover its current production sources/, fn ->
      CompiledGraph.load!(directory, Path.join(directory, "_build/test"))
    end
  end

  test "projects are read from apps/*/mix.exs, in dependency order, without the simulator" do
    directory = Path.join(System.tmp_dir!(), "projects_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(directory) end)

    for {dir, app, deps} <- [
          {"cadence_fleet", "cadence_fleet", ["cadence_platform", "cadence_models"]},
          {"cadence_models", "cadence_models", ["cadence_platform"]},
          {"cadence_platform", "cadence_platform", []},
          {"cadence_simulator", "cadence_simulator", ["cadence_platform"]},
          {"cadence", "cadence", ["cadence_fleet"]}
        ] do
      File.mkdir_p!(Path.join(directory, "apps/#{dir}"))
      deps = Enum.map_join(deps, ", ", &"{:#{&1}, path: \"../#{&1}\"}")

      File.write!(
        Path.join(directory, "apps/#{dir}/mix.exs"),
        "def project, do: [app: :#{app}, deps: [#{deps}, {:jason, \"~> 1.0\"}]]\n"
      )
    end

    assert CompiledGraph.projects(directory) == [
             {:cadence_platform, "apps/cadence_platform"},
             {:cadence_models, "apps/cadence_models"},
             {:cadence_fleet, "apps/cadence_fleet"},
             {:cadence, "apps/cadence"}
           ]

    assert CompiledGraph.project_roots(directory) |> List.first() == "apps/cadence_platform"
  end

  defp entry(path, modules, references \\ []),
    do:
      Map.merge(
        %{path: path, modules: modules, runtime: [], export: [], compile: []},
        Map.new(references)
      )
end
