defmodule CadenceWorkspace.MixProject do
  use Mix.Project

  # ADR-025 section 2, in dependency order. The layers that are their own app run their whole suite
  # (boot check included) with `mix test` in that app; the others still run inside `:cadence`,
  # layer by layer, with their no-start boot suites (`@plane_layers`). Each extraction node moves
  # its layer from the second list to the first. An extracted layer may still keep a few no-start
  # tests of its own (`plane_test/<layer>` in its app): `@no_start_layers`.
  @app_layers [:platform, :data, :management, :control]
  @plane_layers [:reads]
  @no_start_layers [:data, :management, :control | @plane_layers]

  @child_apps [
    :cadence_platform,
    :cadence_data,
    :cadence_management,
    :cadence_control,
    :cadence,
    :cadence_boundary,
    :cadence_semantics,
    :cadence_capabilities,
    :cadence_flight_types,
    :cadence_catalog,
    :ccsds,
    :xtce,
    :sgp4,
    :cadence_simulator,
    :cadence_web
  ]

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
      preferred_envs: [
        precommit: :test,
        "precommit.checks": :test,
        "test.fast": :test,
        "test.runtime": :test,
        "test.platform": :test,
        "test.management": :test,
        "test.control": :test,
        "test.data": :test,
        "test.reads": :test,
        "test.planes": :test,
        "test.integration": :test,
        "test.cluster": :test
      ]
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
      "test.platform": [&run_platform_tests/1],
      "test.management": [&run_management_tests/1],
      "test.control": [&run_control_tests/1],
      "test.data": [&run_data_tests/1],
      "test.reads": [&run_reads_tests/1],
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

  # One app's suite: every test file under `test/cadence/<home>/`, then the layer's boot and
  # no-start tests under `plane_test/<layer>/`. A test lives in the folder of the lowest app that
  # can compile it (TS, S0 design 7.4); `test/cadence/root/` holds what needs composition modules.
  # `planes/scripts/TS/check_homes.exs` verifies the folders.
  defp run_platform_tests(args), do: run_app_tests(:platform, args)

  # The Management app's own suite (its boot check included: it starts no process of its own), then
  # its three tests that need the application down (`plane_test/management`, run with `--no-start`).
  defp run_management_tests(args) do
    run_app_tests(:management, args)
    run_plane_test(:management, args)
  end

  # The Control app's own suite (its boot check included), then its tests that need the application
  # down (`plane_test/control`, run with `--no-start`).
  defp run_control_tests(args) do
    run_app_tests(:control, args)
    run_plane_test(:control, args)
  end

  # The Data app's own suite (its boot check included), then its tests that need the application
  # down (`plane_test/data` and five runtime tests, run with `--no-start`).
  defp run_data_tests(args) do
    run_app_tests(:data, args)
    run_plane_test(:data, args)
  end

  defp run_reads_tests(args), do: run_layer_tests(:reads, args)

  defp run_root_tests(args) do
    run_workspace_test(
      with_test_env(projects: [:cadence], task_args: ["test/cadence/root" | args])
    )
  end

  # An extracted layer's suite is its app's own `mix test`, with its boot check among the tests.
  defp run_app_tests(layer, args) when layer in @app_layers do
    run_workspace_test(with_test_env(projects: [:"cadence_#{layer}"], task_args: args))
  end

  defp run_layer_tests(layer, args) do
    run_workspace_test(
      with_test_env(projects: [:cadence], task_args: ["test/cadence/#{layer}" | args])
    )

    run_plane_test(layer, args)
  end

  # The boot-isolation suites of every layer, with the application not started.
  defp run_plane_tests(args) do
    Enum.each(@app_layers, &run_app_tests(&1, ["test/cadence/#{&1}/boot_test.exs" | args]))
    Enum.each(@no_start_layers, &run_plane_test(&1, args))
  end

  defp run_plane_test(layer, args) do
    run_workspace_test(plane_test_options(layer, task_args: args))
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

  # A plane's no-start tests live in the app that owns the layer, or still in `:cadence`.
  defp plane_test_project(plane) when plane in @app_layers, do: :"cadence_#{plane}"
  defp plane_test_project(_plane), do: :cadence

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

  defp child_path(:cadence_platform), do: "apps/cadence_platform"
  defp child_path(:cadence_data), do: "apps/cadence_data"
  defp child_path(:cadence_management), do: "apps/cadence_management"
  defp child_path(:cadence_control), do: "apps/cadence_control"
  defp child_path(:cadence), do: "apps/cadence"
  defp child_path(:cadence_catalog), do: "packages/cadence_catalog"
  defp child_path(:cadence_boundary), do: "packages/cadence_boundary"
  defp child_path(:cadence_semantics), do: "packages/cadence_semantics"
  defp child_path(:cadence_capabilities), do: "packages/cadence_capabilities"
  defp child_path(:cadence_flight_types), do: "packages/cadence_flight_types"
  defp child_path(:ccsds), do: "packages/ccsds"
  defp child_path(:xtce), do: "packages/xtce"
  defp child_path(:sgp4), do: "packages/sgp4"
  defp child_path(:cadence_simulator), do: "apps/cadence_simulator"
  defp child_path(:cadence_web), do: "apps/cadence_web"

  defp plane_test_paths(:data) do
    [
      "plane_test/data",
      "test/cadence/data/runtime/ingress_persistence_projector_test.exs",
      "test/cadence/data/runtime/processed_ingress_batch_test.exs",
      "test/cadence/data/runtime/provider_ingress_executor_test.exs",
      "test/cadence/data/runtime/timer_service_test.exs",
      "test/cadence/data/runtime/transport_runtime_test.exs"
    ]
  end

  defp plane_test_paths(plane), do: ["plane_test/#{plane}"]
end
