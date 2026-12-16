defmodule CadenceWorkspace.MixProject do
  use Mix.Project

  # The layer and area apps, in dependency order (ADR-025 section 2, ADR-026 section 1). One entry
  # per app: its name (the app is `:cadence_<name>`, its suite folder `test/cadence/<name>/`) and the
  # paths of its no-start tests, which run with the application down (empty for none). An extraction
  # node adds its area's line here; `test.<name>`, `test.planes`, `format.all` and the project paths
  # all come from this list.
  @area_apps [
    platform: [],
    mission_runtime: [
      "plane_test/mission_runtime",
      "test/cadence/mission_runtime/engine/processed_ingress_batch_test.exs",
      "test/cadence/mission_runtime/engine/timer_service_test.exs",
      "test/cadence/mission_runtime/engine/transport_runtime_test.exs"
    ],
    attention: [],
    models: [],
    fleet: ["plane_test/fleet"],
    data_connections: [],
    ground_network: [],
    contacts: [],
    contact_planning: [],
    telemetry: [
      "plane_test/telemetry",
      "test/cadence/telemetry/mission_runtime/engine/ingress_persistence_projector_test.exs",
      "test/cadence/telemetry/mission_runtime/engine/provider_ingress_executor_test.exs"
    ],
    commanding: ["plane_test/commanding"],
    data: ["plane_test/data"],
    management: ["plane_test/management"],
    control: ["plane_test/control"],
    reads: ["plane_test/reads"]
  ]

  # The apps that are not layer or area apps, with their directories, after the area apps.
  @other_apps [
    cadence: "apps/cadence",
    cadence_boundary: "packages/cadence_boundary",
    cadence_semantics: "packages/cadence_semantics",
    cadence_capabilities: "packages/cadence_capabilities",
    cadence_flight_types: "packages/cadence_flight_types",
    cadence_contributions: "packages/cadence_contributions",
    cadence_catalog: "packages/cadence_catalog",
    ccsds: "packages/ccsds",
    xtce: "packages/xtce",
    sgp4: "packages/sgp4",
    cadence_simulator: "apps/cadence_simulator",
    cadence_web: "apps/cadence_web"
  ]

  @area_app_names for {name, _} <- @area_apps, do: :"cadence_#{name}"
  @child_apps @area_app_names ++ Keyword.keys(@other_apps)

  def project do
    [
      app: :cadence_workspace,
      workspace: [type: :workspace],
      elixirc_paths: [],
      version: "0.1.0",
      elixir: "~> 1.15",
      deps: deps(),
      aliases: aliases()
    ]
  end

  def cli do
    [
      preferred_envs:
        [
          precommit: :test,
          "precommit.checks": :test,
          "test.fast": :test,
          "test.runtime": :test,
          "test.root": :test,
          "test.planes": :test,
          "test.integration": :test,
          "test.cluster": :test
        ] ++ for({name, _} <- @area_apps, do: {:"test.#{name}", :test})
    ]
  end

  defp deps do
    [
      {:cadence_simulator, path: "apps/cadence_simulator", env: Mix.env(), runtime: false},
      {:cadence_web, path: "apps/cadence_web", env: Mix.env(), runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:libcluster, "~> 3.5"},
      {:workspace, "~> 0.3", only: [:dev, :test], runtime: false}
    ]
  end

  defp aliases do
    area_tests = for {name, _} <- @area_apps, do: {:"test.#{name}", [&run_area_tests(name, &1)]}

    area_tests ++ base_aliases()
  end

  defp base_aliases do
    [
      setup: ["deps.get", workspace_command("deps.get")],
      "cadence.scale.run": [&run_scale/1],
      "cadence_simulator.load": [
        workspace_command("cadence_simulator.load", projects: [:cadence_simulator])
      ],
      "format.all": [&run_format_all/1],
      test: [workspace_test_command()],
      "test.fast": [
        workspace_test_command(
          task_args: ["--exclude", "runtime", "--exclude", "config", "--exclude", "integration"]
        )
      ],
      "test.cluster": ["run --no-start dev/otp_cluster/run.exs"],
      "test.runtime": [
        workspace_test_command(projects: [:cadence], task_args: ["--only", "runtime"])
      ],
      "test.root": [&run_root_tests/1],
      "test.planes": [&run_plane_tests/1],
      "test.integration": [
        workspace_test_command(
          projects: [:cadence, :cadence_simulator, :cadence_web],
          task_args: ["--only", "integration"]
        )
      ],
      "precommit.checks": [
        "format.all",
        workspace_command("compile",
          env: [{"MIX_ENV", "test"}],
          task_args: ["--warnings-as-errors"]
        ),
        "credo --strict",
        "workspace.check",
        workspace_command("cadence.extensions.check",
          projects: [:cadence],
          env: [{"MIX_ENV", "test"}]
        ),
        workspace_command("cadence.architecture.check",
          projects: [:cadence],
          env: [{"MIX_ENV", "test"}],
          task_args: ["--summary"]
        )
      ],
      precommit: [
        "precommit.checks",
        "test.cluster",
        "test.planes",
        "test"
      ]
    ]
  end

  defp run_scale(args) do
    if Enum.any?(args, &(&1 == "--spacecraft" or String.starts_with?(&1, "--spacecraft="))) do
      Mix.Task.run("run", [
        "--no-start",
        "-r",
        "dev/scale_run.exs",
        "-e",
        "Cadence.Dev.ScaleRun.boot(System.argv())",
        "--" | args
      ])
    else
      run_child_mix_command(:cadence, ["cadence.scale.run" | args])
    end
  end

  defp workspace_test_command(opts \\ []) do
    workspace_command("test", with_test_env(opts))
  end

  # One app's suite: every test file under `test/cadence/<home>/`, then the app's no-start tests
  # (`plane_test/<name>` and listed files, run with the application down). A test lives in the folder
  # of the lowest app that can compile it (ADR-025); `test/cadence/root/` holds what needs composition
  # modules. `scripts/architecture/check_test_homes.exs` verifies the folders. The app's own suite
  # includes its boot check.
  defp run_area_tests(name, args) do
    run_app_tests(name, args)
    run_plane_test(name, args)
  end

  defp run_root_tests(args) do
    run_workspace_test(
      with_test_env(projects: [:cadence], task_args: ["test/cadence/root" | args])
    )
  end

  # An app's suite is its own `mix test`, with its boot check among the tests.
  defp run_app_tests(name, args) do
    run_workspace_test(with_test_env(projects: [:"cadence_#{name}"], task_args: args))
  end

  # The boot-isolation suites of every app, with the application not started.
  defp run_plane_tests(args) do
    Enum.each(@area_apps, fn {name, _} ->
      run_app_tests(name, ["test/cadence/#{name}/boot_test.exs" | args])
    end)

    Enum.each(@area_apps, fn {name, _} -> run_plane_test(name, args) end)
  end

  # An app with no no-start tests has nothing to run here.
  defp run_plane_test(name, args) do
    if plane_test_paths(name) != [] do
      run_workspace_test(plane_test_options(name, task_args: args))
    end
  end

  defp run_workspace_test(opts) do
    Mix.Task.reenable("workspace.run")
    Mix.Task.run("workspace.run", workspace_command_args("test", opts))
  end

  defp plane_test_options(plane, opts) do
    task_args = ["--no-start" | plane_test_paths(plane)] ++ Keyword.get(opts, :task_args, [])
    env = [{"CADENCE_TEST_PLANE", Atom.to_string(plane)} | Keyword.get(opts, :env, [])]

    opts
    |> Keyword.put(:projects, [plane_test_project(plane)])
    |> Keyword.put(:env, env)
    |> Keyword.put(:task_args, task_args)
    |> with_test_env()
  end

  # An app's no-start tests live in the app itself.
  defp plane_test_project(name), do: :"cadence_#{name}"

  defp with_test_env(opts) do
    Keyword.update(opts, :env, [{"MIX_ENV", "test"}], &[{"MIX_ENV", "test"} | &1])
  end

  defp workspace_command(task, opts \\ []) do
    ["workspace.run" | workspace_command_args(task, opts)]
    |> Enum.join(" ")
  end

  defp workspace_command_args(task, opts) do
    project_args =
      opts
      |> Keyword.get(:projects, [])
      |> Enum.flat_map(&["-p", Atom.to_string(&1)])

    env_args =
      opts
      |> Keyword.get(:env, [])
      |> Enum.flat_map(fn {name, value} -> ["--env-var", "#{name}=#{value}"] end)

    task_args = Keyword.get(opts, :task_args, [])

    ["-t", task, "--order", "postorder", "--early-stop"]
    |> Kernel.++(project_args)
    |> Kernel.++(env_args)
    |> Kernel.++(["--" | task_args])
  end

  defp run_format_all(args) do
    option_args = Enum.filter(args, &String.starts_with?(&1, "-"))
    path_args = args -- option_args

    if path_args == [] do
      Mix.Task.run("format", option_args)
      Enum.each(@child_apps, &run_child_mix_command(&1, ["format" | option_args]))
    else
      root_paths = Enum.reject(path_args, &known_child_path_arg?/1)

      if root_paths != [] do
        Mix.Task.run("format", option_args ++ root_paths)
      end

      Enum.each(@child_apps, &run_child_format(&1, path_args, option_args))
    end
  end

  defp run_child_format(app, path_args, option_args) do
    child_paths =
      path_args
      |> Enum.filter(&child_path_arg?(&1, app))
      |> Enum.map(&child_relative_arg(&1, app))

    if child_paths != [] do
      run_child_mix_command(app, ["format" | option_args ++ child_paths])
    end
  end

  defp child_path_arg?(arg, app) when is_binary(arg) and is_atom(app) do
    path = child_path(app)
    arg == path or String.starts_with?(arg, path <> "/")
  end

  defp known_child_path_arg?(arg) when is_binary(arg) do
    Enum.any?(@child_apps, &child_path_arg?(arg, &1))
  end

  defp child_relative_arg(arg, app) do
    path = child_path(app)

    if arg == path, do: ".", else: String.replace_prefix(arg, path <> "/", "")
  end

  defp run_child_mix_command(app, args, extra_env \\ [])
       when is_atom(app) and is_list(args) and is_list(extra_env) do
    {_output, status} =
      System.cmd("mix", args,
        cd: child_path(app),
        env: [{"MIX_ENV", Atom.to_string(Mix.env())} | extra_env],
        into: IO.stream(:stdio, :line),
        stderr_to_stdout: true
      )

    if status != 0 do
      Mix.raise("#{app} mix command failed: mix #{Enum.join(args, " ")}")
    end
  end

  defp child_path(app) do
    case Keyword.fetch(@other_apps, app) do
      {:ok, path} -> path
      :error -> "apps/#{app}"
    end
  end

  defp plane_test_paths(name), do: Keyword.fetch!(@area_apps, name)
end
