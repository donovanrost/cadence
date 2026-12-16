# Product areas (ADR-026 section 1; X0 design 2.3): the direction matrix between area apps, in
# dependency order. An area app is tagged `{:layer, :area}` and `{:area, <name>}`; it may depend on the
# areas listed here, Platform and the foundation libraries. An extraction node adds its area's tag
# only: the allowed tags, the check and the planes' and composition's allowance come from this list.
area_deps = [
  mission_runtime: [],
  attention: [],
  models: [],
  data_connections: [:mission_runtime],
  fleet: [:models, :mission_runtime, :attention],
  ground_network: [:models, :fleet, :mission_runtime, :attention],
  contacts: [:fleet, :ground_network, :data_connections, :mission_runtime, :attention],
  contact_planning: [:fleet, :ground_network, :contacts, :attention],
  telemetry: [:models, :fleet, :data_connections, :mission_runtime, :attention],
  commanding: [
    :models,
    :fleet,
    :ground_network,
    :contacts,
    :telemetry,
    :mission_runtime,
    :attention
  ],
  workspace: [
    :mission_runtime,
    :attention,
    :models,
    :data_connections,
    :fleet,
    :ground_network,
    :contacts,
    :contact_planning,
    :telemetry,
    :commanding
  ]
]

area_tags = for {area, _} <- area_deps, do: {:area, area}

area_checks =
  for {area, deps} <- area_deps do
    [
      id: :"#{area}_boundaries",
      module: Workspace.Checks.EnforceBoundaries,
      description:
        "the #{area} area only depends on Platform, foundation libraries and #{inspect(deps)} (ADR-026 section 2)",
      opts: [
        tag: {:area, area},
        allowed_tags: Enum.map(deps, &{:area, &1}) ++ [{:layer, :platform}, {:layer, :foundation}]
      ]
    ]
  end

[
  ignore_paths: ["cover", "deps", "frontend", "legacy", "priv", "var"],
  checks:
    [
      [
        id: :valid_layers,
        module: Workspace.Checks.ValidateTags,
        description: "Cadence projects use only recognized architecture layers",
        opts: [
          allowed:
            [
              {:layer, :foundation},
              {:layer, :platform},
              {:layer, :data},
              {:layer, :management},
              {:layer, :control},
              {:layer, :reads},
              {:layer, :composition},
              {:layer, :application},
              {:layer, :area}
            ] ++ area_tags
        ]
      ],
      [
        id: :required_layer,
        module: Workspace.Checks.RequiredScopeTag,
        description: "every Cadence project declares one architecture layer",
        opts: [scope: :layer]
      ],
      [
        id: :foundation_boundaries,
        module: Workspace.Checks.EnforceBoundaries,
        description: "foundation libraries only depend on foundation libraries",
        opts: [
          tag: {:layer, :foundation},
          allowed_tags: [{:layer, :foundation}]
        ]
      ],
      [
        id: :platform_boundaries,
        module: Workspace.Checks.EnforceBoundaries,
        description:
          "the Platform layer only depends on foundation libraries (ADR-025 section 2)",
        opts: [
          tag: {:layer, :platform},
          allowed_tags: [{:layer, :foundation}]
        ]
      ],
      [
        id: :data_boundaries,
        module: Workspace.Checks.EnforceBoundaries,
        description:
          "the Data layer only depends on Platform and foundation libraries (ADR-025 section 2)",
        opts: [
          tag: {:layer, :data},
          allowed_tags: [{:layer, :platform}, {:layer, :foundation}, {:layer, :area}] ++ area_tags
        ]
      ],
      [
        id: :management_boundaries,
        module: Workspace.Checks.EnforceBoundaries,
        description:
          "the Management layer only depends on Platform and foundation libraries, never on Data (ADR-025 section 2)",
        opts: [
          tag: {:layer, :management},
          allowed_tags: [{:layer, :platform}, {:layer, :foundation}, {:layer, :area}] ++ area_tags
        ]
      ],
      [
        id: :control_boundaries,
        module: Workspace.Checks.EnforceBoundaries,
        description:
          "the Control layer only depends on Management, Data, Platform and foundation libraries, never on Reads (ADR-025 section 2)",
        opts: [
          tag: {:layer, :control},
          allowed_tags:
            [
              {:layer, :management},
              {:layer, :data},
              {:layer, :platform},
              {:layer, :foundation},
              {:layer, :area}
            ] ++ area_tags
        ]
      ],
      [
        id: :reads_boundaries,
        module: Workspace.Checks.EnforceBoundaries,
        description:
          "the Reads layer only depends on Control, Management, Data, Platform and foundation libraries (ADR-025 section 2)",
        opts: [
          tag: {:layer, :reads},
          allowed_tags:
            [
              {:layer, :control},
              {:layer, :management},
              {:layer, :data},
              {:layer, :platform},
              {:layer, :foundation},
              {:layer, :area}
            ] ++ area_tags
        ]
      ],
      # `apps/cadence`: the composition root. It wires the layer apps and is depended on by the
      # edge apps (web, simulator) only.
      [
        id: :composition_boundaries,
        module: Workspace.Checks.EnforceBoundaries,
        description:
          "the composition root only depends on Reads, Control, Management, Data, Platform and foundation libraries",
        opts: [
          tag: {:layer, :composition},
          allowed_tags:
            [
              {:layer, :reads},
              {:layer, :control},
              {:layer, :management},
              {:layer, :data},
              {:layer, :platform},
              {:layer, :foundation},
              {:layer, :area}
            ] ++ area_tags
        ]
      ],
      [
        id: :application_boundaries,
        module: Workspace.Checks.EnforceBoundaries,
        description:
          "applications only depend on the composition root, the layers and foundation libraries",
        opts: [
          tag: {:layer, :application},
          allowed_tags:
            [
              {:layer, :composition},
              {:layer, :reads},
              {:layer, :control},
              {:layer, :management},
              {:layer, :data},
              {:layer, :platform},
              {:layer, :foundation},
              {:layer, :area}
            ] ++ area_tags
        ]
      ]
    ] ++ area_checks
]
