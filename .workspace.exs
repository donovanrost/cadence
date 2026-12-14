[
  ignore_paths: ["cover", "deps", "frontend", "legacy", "priv", "var"],
  checks: [
    [
      id: :valid_layers,
      module: Workspace.Checks.ValidateTags,
      description: "Cadence projects use only recognized architecture layers",
      opts: [
        allowed: [
          {:layer, :foundation},
          {:layer, :platform},
          {:layer, :data},
          {:layer, :management},
          {:layer, :control},
          {:layer, :reads},
          {:layer, :composition},
          {:layer, :application}
        ]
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
      description: "the Platform layer only depends on foundation libraries (ADR-025 section 2)",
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
        allowed_tags: [{:layer, :platform}, {:layer, :foundation}]
      ]
    ],
    [
      id: :management_boundaries,
      module: Workspace.Checks.EnforceBoundaries,
      description:
        "the Management layer only depends on Platform and foundation libraries, never on Data (ADR-025 section 2)",
      opts: [
        tag: {:layer, :management},
        allowed_tags: [{:layer, :platform}, {:layer, :foundation}]
      ]
    ],
    [
      id: :control_boundaries,
      module: Workspace.Checks.EnforceBoundaries,
      description:
        "the Control layer only depends on Management, Data, Platform and foundation libraries, never on Reads (ADR-025 section 2)",
      opts: [
        tag: {:layer, :control},
        allowed_tags: [
          {:layer, :management},
          {:layer, :data},
          {:layer, :platform},
          {:layer, :foundation}
        ]
      ]
    ],
    [
      id: :reads_boundaries,
      module: Workspace.Checks.EnforceBoundaries,
      description:
        "the Reads layer only depends on Control, Management, Data, Platform and foundation libraries (ADR-025 section 2)",
      opts: [
        tag: {:layer, :reads},
        allowed_tags: [
          {:layer, :control},
          {:layer, :management},
          {:layer, :data},
          {:layer, :platform},
          {:layer, :foundation}
        ]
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
        allowed_tags: [
          {:layer, :reads},
          {:layer, :control},
          {:layer, :management},
          {:layer, :data},
          {:layer, :platform},
          {:layer, :foundation}
        ]
      ]
    ],
    [
      id: :application_boundaries,
      module: Workspace.Checks.EnforceBoundaries,
      description:
        "applications only depend on the composition root, the layers and foundation libraries",
      opts: [
        tag: {:layer, :application},
        allowed_tags: [
          {:layer, :composition},
          {:layer, :reads},
          {:layer, :control},
          {:layer, :management},
          {:layer, :data},
          {:layer, :platform},
          {:layer, :foundation}
        ]
      ]
    ]
  ]
]
