[
  %{
    seq: 0,
    key: "Cadence.Fleet.AuditSources.RevisionEvents|mission-gold-a|config:revision:3:t9|0",
    event: %{
      id: "config:revision:3:t9",
      reason: "reason 2",
      at: {:t, 9},
      action: "Rolled back to r1",
      target: %{id: "3", label: "r3", kind: "revision"},
      kind: "config",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 0
  },
  %{
    seq: 1,
    key: "Cadence.Fleet.AuditSources.RevisionEvents|mission-gold-a|config:revision:2:t8|0",
    event: %{
      id: "config:revision:2:t8",
      reason: "reason 1",
      at: {:t, 8},
      action: "Applied r2 · 1 change",
      target: %{id: "2", label: "r2", kind: "revision"},
      kind: "config",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 0
  },
  %{
    seq: 2,
    key: "Cadence.Fleet.AuditSources.RevisionEvents|mission-gold-a|config:revision:1:t55|0",
    event: %{
      id: "config:revision:1:t55",
      reason: "Configuration as of the start of the revision ledger",
      at: {:t, 55},
      action: "Applied r1 · 0 changes",
      target: %{id: "1", label: "r1", kind: "revision"},
      kind: "config",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "cadence", name: "Cadence", kind: "system"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 0
  },
  %{
    seq: 0,
    key:
      "Cadence.Workspace.OrganizationAudit.SettingsEvents|mission-gold-a|config:settings:cadence.governance:t5|0",
    event: %{
      id: "config:settings:cadence.governance:t5",
      reason: nil,
      at: {:t, 5},
      action: "Changed Governance settings",
      target: %{id: "cadence.governance", label: "Governance", kind: "settings"},
      kind: "config",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 1
  },
  %{
    seq: 1,
    key:
      "Cadence.Workspace.OrganizationAudit.SettingsEvents|mission-gold-a|config:settings:cadence.governance:t5|1",
    event: %{
      id: "config:settings:cadence.governance:t5",
      reason: nil,
      at: {:t, 5},
      action:
        "Tightened approval on Alpha: Applies without approval → Needs a second person's approval",
      target: %{id: "cadence.governance", label: "Governance", kind: "settings"},
      kind: "config",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: nil, kind: "user"},
      change: %{
        after: %{override: true, approval_requirement: "independent"},
        before: %{override: false, approval_requirement: "direct"}
      }
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 1
  },
  %{
    seq: 2,
    key:
      "Cadence.Workspace.OrganizationAudit.SettingsEvents|mission-gold-a|config:settings:cadence.configuration:t4|0",
    event: %{
      id: "config:settings:cadence.configuration:t4",
      reason: nil,
      at: {:t, 4},
      action: "Changed Configuration settings",
      target: %{
        id: "cadence.configuration",
        label: "Configuration",
        kind: "settings"
      },
      kind: "config",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 1
  },
  %{
    seq: 0,
    key:
      "Cadence.Commanding.AuditSources.CommandEvents|mission-gold-a|commanding:command_group_event:gold-event-grp-gold-3-aborted|0",
    event: %{
      id: "commanding:command_group_event:gold-event-grp-gold-3-aborted",
      reason: "Changed plan",
      at: {:t, 23},
      action: "Aborted SET_MODE for 1 spacecraft: 2 uplinks canceled, 0 already sent",
      target: %{
        id: "grp-gold-3",
        label: "SET_MODE for 1 spacecraft",
        kind: "command_group"
      },
      kind: "commanding",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 2
  },
  %{
    seq: 1,
    key:
      "Cadence.Commanding.AuditSources.CommandEvents|mission-gold-a|commanding:command_group_event:gold-event-grp-gold-3-submitted|0",
    event: %{
      id: "commanding:command_group_event:gold-event-grp-gold-3-submitted",
      reason: nil,
      at: {:t, 22},
      action: "Resent SET_MODE for 1 spacecraft (sent back at 01:46Z: “Heater test”)",
      target: %{
        id: "grp-gold-3",
        label: "SET_MODE for 1 spacecraft",
        kind: "command_group"
      },
      kind: "commanding",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 2
  },
  %{
    seq: 2,
    key:
      "Cadence.Commanding.AuditSources.CommandEvents|mission-gold-a|commanding:command_group_event:gold-event-grp-gold-2-sent_back|0",
    event: %{
      id: "commanding:command_group_event:gold-event-grp-gold-2-sent_back",
      reason: "Add a station",
      at: {:t, 21},
      action: "Sent back SET_MODE for 1 spacecraft",
      target: %{
        id: "grp-gold-2",
        label: "SET_MODE for 1 spacecraft",
        kind: "command_group"
      },
      kind: "commanding",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-kit", name: "Kit", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 2
  },
  %{
    seq: 3,
    key:
      "Cadence.Commanding.AuditSources.CommandEvents|mission-gold-a|commanding:command_group_event:gold-event-grp-gold-2-submitted|0",
    event: %{
      id: "commanding:command_group_event:gold-event-grp-gold-2-submitted",
      reason: nil,
      at: {:t, 20},
      action: "Submitted SET_MODE for 1 spacecraft",
      target: %{
        id: "grp-gold-2",
        label: "SET_MODE for 1 spacecraft",
        kind: "command_group"
      },
      kind: "commanding",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 2
  },
  %{
    seq: 4,
    key:
      "Cadence.Commanding.AuditSources.CommandEvents|mission-gold-a|commanding:command_group_event:gold-event-grp-gold-1-hold_acknowledged|0",
    event: %{
      id: "commanding:command_group_event:gold-event-grp-gold-1-hold_acknowledged",
      reason: "Seen",
      at: {:t, 19},
      action: "Acknowledged the Link HOLD on SET_MODE for 1 spacecraft",
      target: %{
        id: "grp-gold-1",
        label: "SET_MODE for 1 spacecraft",
        kind: "command_group"
      },
      kind: "commanding",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 2
  },
  %{
    seq: 5,
    key:
      "Cadence.Commanding.AuditSources.CommandEvents|mission-gold-a|commanding:command_group_event:gold-event-grp-gold-1-released_on_contact|0",
    event: %{
      id: "commanding:command_group_event:gold-event-grp-gold-1-released_on_contact",
      reason: nil,
      at: {:t, 18},
      action: "Released 2 uplinks of SET_MODE for 1 spacecraft into its contact",
      target: %{
        id: "grp-gold-1",
        label: "SET_MODE for 1 spacecraft",
        kind: "command_group"
      },
      kind: "commanding",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-kit", name: "Kit", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 2
  },
  %{
    seq: 6,
    key:
      "Cadence.Commanding.AuditSources.CommandEvents|mission-gold-a|commanding:command_group_event:gold-event-grp-gold-1-member_canceled|0",
    event: %{
      id: "commanding:command_group_event:gold-event-grp-gold-1-member_canceled",
      reason: "Wrong spacecraft",
      at: {:t, 17},
      action: "Canceled Set mode on Asteria from SET_MODE for 1 spacecraft",
      target: %{
        id: "grp-gold-1",
        label: "SET_MODE for 1 spacecraft",
        kind: "command_group"
      },
      kind: "commanding",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-kit", name: "Kit", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 2
  },
  %{
    seq: 7,
    key:
      "Cadence.Commanding.AuditSources.CommandEvents|mission-gold-a|commanding:command_group_event:gold-event-grp-gold-1-approved|0",
    event: %{
      id: "commanding:command_group_event:gold-event-grp-gold-1-approved",
      reason: "Go ahead",
      at: {:t, 16},
      action: "Gave GO on SET_MODE for 1 spacecraft",
      target: %{
        id: "grp-gold-1",
        label: "SET_MODE for 1 spacecraft",
        kind: "command_group"
      },
      kind: "commanding",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-kit", name: "Kit", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 2
  },
  %{
    seq: 8,
    key:
      "Cadence.Commanding.AuditSources.CommandEvents|mission-gold-a|commanding:command_group_event:gold-event-grp-gold-1-submitted|0",
    event: %{
      id: "commanding:command_group_event:gold-event-grp-gold-1-submitted",
      reason: nil,
      at: {:t, 15},
      action: "Submitted SET_MODE for 1 spacecraft · needs a second GO",
      target: %{
        id: "grp-gold-1",
        label: "SET_MODE for 1 spacecraft",
        kind: "command_group"
      },
      kind: "commanding",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 2
  },
  %{
    seq: 9,
    key:
      "Cadence.Commanding.AuditSources.CommandEvents|mission-gold-a|commanding:command_group_cancel:grp-gold-1:spacecraft_archived|0",
    event: %{
      id: "commanding:command_group_cancel:grp-gold-1:spacecraft_archived",
      reason: nil,
      at: {:t, 26},
      action: "Canceled 3 uplinks of SET_MODE for 1 spacecraft: Asteria was archived",
      target: %{
        id: "grp-gold-1",
        label: "SET_MODE for 1 spacecraft",
        kind: "command_group"
      },
      kind: "commanding",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "cadence:expiry", name: "Cadence", kind: "service"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 2
  },
  %{
    seq: 0,
    key:
      "Cadence.Telemetry.AuditSources.AlarmEvents|mission-gold-a|alarms:alarm:ep-alarm-2:t32|0",
    event: %{
      id: "alarms:alarm:ep-alarm-2:t32",
      reason: nil,
      at: {:t, 32},
      action: "Unassigned an alarm",
      target: %{id: "ep-alarm-2", label: "an alarm", kind: "alarm"},
      kind: "alarms",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 3
  },
  %{
    seq: 1,
    key:
      "Cadence.Telemetry.AuditSources.AlarmEvents|mission-gold-a|alarms:alarm:ep-alarm-2:t31|0",
    event: %{
      id: "alarms:alarm:ep-alarm-2:t31",
      reason: nil,
      at: {:t, 31},
      action: "Handed off an alarm",
      target: %{id: "ep-alarm-2", label: "an alarm", kind: "alarm"},
      kind: "alarms",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-kit", name: "Kit", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 3
  },
  %{
    seq: 2,
    key:
      "Cadence.Telemetry.AuditSources.AlarmEvents|mission-gold-a|alarms:alarm:ep-alarm-1:t30|0",
    event: %{
      id: "alarms:alarm:ep-alarm-1:t30",
      reason: "Heater cycling",
      at: {:t, 30},
      action: "Added a note to Battery temperature",
      target: %{id: "ep-alarm-1", label: "Battery temperature", kind: "alarm"},
      kind: "alarms",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-kit", name: "Kit", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 3
  },
  %{
    seq: 3,
    key:
      "Cadence.Telemetry.AuditSources.AlarmEvents|mission-gold-a|alarms:alarm:ep-alarm-1:t29|0",
    event: %{
      id: "alarms:alarm:ep-alarm-1:t29",
      reason: nil,
      at: {:t, 29},
      action: "Assigned Battery temperature",
      target: %{id: "ep-alarm-1", label: "Battery temperature", kind: "alarm"},
      kind: "alarms",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 3
  },
  %{
    seq: 4,
    key:
      "Cadence.Telemetry.AuditSources.AlarmEvents|mission-gold-a|alarms:alarm:ep-alarm-1:t28|0",
    event: %{
      id: "alarms:alarm:ep-alarm-1:t28",
      reason: nil,
      at: {:t, 28},
      action: "Acknowledged Battery temperature",
      target: %{id: "ep-alarm-1", label: "Battery temperature", kind: "alarm"},
      kind: "alarms",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 3
  },
  %{
    seq: 0,
    key:
      "Cadence.ContactPlanning.AuditSources.PlanEvents|mission-gold-a|contacts:contact_plan:plan-gold-1:t35|0",
    event: %{
      id: "contacts:contact_plan:plan-gold-1:t35",
      reason: nil,
      at: {:t, 35},
      action: "Approved contact plan v2",
      target: %{id: "plan-gold-1", label: "Contact plan", kind: "contact_plan"},
      kind: "contacts",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 4
  },
  %{
    seq: 1,
    key:
      "Cadence.ContactPlanning.AuditSources.PlanEvents|mission-gold-a|contacts:contact_plan:plan-gold-1:t34|0",
    event: %{
      id: "contacts:contact_plan:plan-gold-1:t34",
      reason: "Gaps over the pole",
      at: {:t, 34},
      action: "Rejected contact plan v1",
      target: %{id: "plan-gold-1", label: "Contact plan", kind: "contact_plan"},
      kind: "contacts",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 4
  },
  %{
    seq: 0,
    key:
      "Cadence.ContactPlanning.AuditSources.PolicyEvents|mission-gold-a|contacts:planning_policy:policy-gold-a:proposed:2|0",
    event: %{
      id: "contacts:planning_policy:policy-gold-a:proposed:2",
      reason: "Version 2 because",
      at: {:t, 39},
      action: "Proposed planning policy v2",
      target: %{
        id: "policy-gold-a",
        label: "Planning policy",
        kind: "planning_policy"
      },
      kind: "contacts",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-kit", name: nil, kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 5
  },
  %{
    seq: 1,
    key:
      "Cadence.ContactPlanning.AuditSources.PolicyEvents|mission-gold-a|contacts:planning_policy:policy-gold-a:proposed:1|0",
    event: %{
      id: "contacts:planning_policy:policy-gold-a:proposed:1",
      reason: "Version 1 because",
      at: {:t, 37},
      action: "Proposed planning policy v1",
      target: %{
        id: "policy-gold-a",
        label: "Planning policy",
        kind: "planning_policy"
      },
      kind: "contacts",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 5
  },
  %{
    seq: 2,
    key:
      "Cadence.ContactPlanning.AuditSources.PolicyEvents|mission-gold-a|contacts:planning_policy:policy-gold-a:approved:2|0",
    event: %{
      id: "contacts:planning_policy:policy-gold-a:approved:2",
      reason: "Better",
      at: {:t, 40},
      action: "Approved planning policy v2",
      target: %{
        id: "policy-gold-a",
        label: "Planning policy",
        kind: "planning_policy"
      },
      kind: "contacts",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 5
  },
  %{
    seq: 3,
    key:
      "Cadence.ContactPlanning.AuditSources.PolicyEvents|mission-gold-a|contacts:planning_policy:policy-gold-a:rejected:1|0",
    event: %{
      id: "contacts:planning_policy:policy-gold-a:rejected:1",
      reason: "Too many passes",
      at: {:t, 38},
      action: "Rejected planning policy v1",
      target: %{
        id: "policy-gold-a",
        label: "Planning policy",
        kind: "planning_policy"
      },
      kind: "contacts",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 5
  },
  %{
    seq: 0,
    key:
      "Cadence.Contacts.AuditSources.ContactEvents|mission-gold-a|contacts:contact_action:ca-gold-1|0",
    event: %{
      id: "contacts:contact_action:ca-gold-1",
      reason: "Antenna fault",
      at: {:t, 41},
      action: "Canceled the contact",
      target: %{id: "sched-ca-gold-1", label: "Contact", kind: "contact"},
      kind: "contacts",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 6
  },
  %{
    seq: 1,
    key:
      "Cadence.Contacts.AuditSources.ContactEvents|mission-gold-a|contacts:contact_action:ca-gold-2|0",
    event: %{
      id: "contacts:contact_action:ca-gold-2",
      reason: "Done",
      at: {:t, 42},
      action: "Ended the contact early",
      target: %{id: "sched-ca-gold-2", label: "Contact", kind: "contact"},
      kind: "contacts",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-kit", name: nil, kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 6
  },
  %{
    seq: 2,
    key:
      "Cadence.Contacts.AuditSources.ContactEvents|mission-gold-a|contacts:contact_action:ca-gold-3|0",
    event: %{
      id: "contacts:contact_action:ca-gold-3",
      reason: nil,
      at: {:t, 43},
      action: "Canceled the contact (provider_failed)",
      target: %{id: "sched-ca-gold-3", label: "Contact", kind: "contact"},
      kind: "contacts",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: nil
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 6
  },
  %{
    seq: 0,
    key:
      "Cadence.Fleet.AuditSources.ModelEvents|mission-gold-a|config:mission_model_revision:model-gold-2:rejected|0",
    event: %{
      id: "config:mission_model_revision:model-gold-2:rejected",
      reason: "wrong limits",
      at: {:t, 11},
      action: "Rejected a catalog revision",
      target: %{
        id: "model-gold-2",
        label: "a catalog revision",
        kind: "mission_model_revision"
      },
      kind: "config",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-kit", name: "Kit", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 7
  },
  %{
    seq: 1,
    key:
      "Cadence.Fleet.AuditSources.ModelEvents|mission-gold-a|config:mission_model_revision:model-gold-1:approved|0",
    event: %{
      id: "config:mission_model_revision:model-gold-1:approved",
      reason: nil,
      at: {:t, 9},
      action:
        "Approved a catalog revision (not compared: no earlier configuration; replay passed)",
      target: %{
        id: "model-gold-1",
        label: "a catalog revision",
        kind: "mission_model_revision"
      },
      kind: "config",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 7
  },
  %{
    seq: 0,
    key:
      "Cadence.DataConnections.AuditSources.DataSourceEvents|mission-gold-a|data:data_source:ds-gold-a:t46|0",
    event: %{
      id: "data:data_source:ds-gold-a:t46",
      reason: nil,
      at: {:t, 46},
      action: "Disabled data source ds-gold-a",
      target: %{id: "ds-gold-a", label: "ds-gold-a", kind: "data_source"},
      kind: "data",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-kit", name: nil, kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 8
  },
  %{
    seq: 1,
    key:
      "Cadence.DataConnections.AuditSources.DataSourceEvents|mission-gold-a|data:data_source:ds-gold-a:t45|0",
    event: %{
      id: "data:data_source:ds-gold-a:t45",
      reason: nil,
      at: {:t, 45},
      action: "Changed data source ds-gold-a",
      target: %{id: "ds-gold-a", label: "ds-gold-a", kind: "data_source"},
      kind: "data",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 8
  },
  %{
    seq: 0,
    key:
      "Cadence.Workspace.OrganizationAudit.DashboardEvents|mission-gold-a|config:dashboard:<id 1>|0",
    event: %{
      id: "config:dashboard:<id 1>",
      reason: nil,
      at: {:t, 58},
      action: "Archived dashboard Power",
      target: %{id: "dash-gold-Power", label: "Power", kind: "dashboard"},
      kind: "config",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 9
  },
  %{
    seq: 0,
    key:
      "Cadence.Workspace.OrganizationAudit.DashboardConfigEvents|mission-gold-a|config:dashboard_config:operational_event:dashboard_config_change:gold-2|0",
    event: %{
      id: "config:dashboard_config:operational_event:dashboard_config_change:gold-2",
      reason: nil,
      at: {:t, 13},
      action: "Retired library widget Thing 2",
      target: %{id: "thing-2", label: "Thing 2", kind: "thing"},
      kind: "config",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 10
  },
  %{
    seq: 1,
    key:
      "Cadence.Workspace.OrganizationAudit.DashboardConfigEvents|mission-gold-a|config:dashboard_config:operational_event:dashboard_config_change:gold-1|0",
    event: %{
      id: "config:dashboard_config:operational_event:dashboard_config_change:gold-1",
      reason: nil,
      at: {:t, 12},
      action: "Created playlist Thing 1",
      target: %{id: "thing-1", label: "Thing 1", kind: "thing"},
      kind: "config",
      mission: %{id: "mission-gold-a", name: "Alpha"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 0,
    scope_mission_id: "mission-gold-a",
    source_pos: 10
  },
  %{
    seq: 0,
    key: "Cadence.Fleet.AuditSources.RevisionEvents|mission-gold-b|config:revision:2:t8|0",
    event: %{
      id: "config:revision:2:t8",
      reason: "reason 1",
      at: {:t, 8},
      action: "Applied r2 · 1 change",
      target: %{id: "2", label: "r2", kind: "revision"},
      kind: "config",
      mission: %{id: "mission-gold-b", name: "Bravo"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 1,
    scope_mission_id: "mission-gold-b",
    source_pos: 0
  },
  %{
    seq: 1,
    key: "Cadence.Fleet.AuditSources.RevisionEvents|mission-gold-b|config:revision:1:t56|0",
    event: %{
      id: "config:revision:1:t56",
      reason: "Configuration as of the start of the revision ledger",
      at: {:t, 56},
      action: "Applied r1 · 0 changes",
      target: %{id: "1", label: "r1", kind: "revision"},
      kind: "config",
      mission: %{id: "mission-gold-b", name: "Bravo"},
      actor: %{id: "cadence", name: "Cadence", kind: "system"}
    },
    mission_pos: 1,
    scope_mission_id: "mission-gold-b",
    source_pos: 0
  },
  %{
    seq: 0,
    key:
      "Cadence.Workspace.OrganizationAudit.SettingsEvents|mission-gold-b|config:settings_migration:mission-gold-b:t6|0",
    event: %{
      id: "config:settings_migration:mission-gold-b:t6",
      reason: nil,
      at: {:t, 6},
      action:
        "Settings now follow the organization except the fields set for this mission. Approval settings stay set for this mission, even where they match the organization.",
      target: nil,
      kind: "config",
      mission: %{id: "mission-gold-b", name: "Bravo"},
      actor: nil
    },
    mission_pos: 1,
    scope_mission_id: "mission-gold-b",
    source_pos: 1
  },
  %{
    seq: 0,
    key:
      "Cadence.Commanding.AuditSources.CommandEvents|mission-gold-b|commanding:command_group_event:gold-event-grp-gold-4-rejected|0",
    event: %{
      id: "commanding:command_group_event:gold-event-grp-gold-4-rejected",
      reason: "Not now",
      at: {:t, 25},
      action: "Gave NO-GO on SET_MODE for 1 spacecraft",
      target: %{
        id: "grp-gold-4",
        label: "SET_MODE for 1 spacecraft",
        kind: "command_group"
      },
      kind: "commanding",
      mission: %{id: "mission-gold-b", name: "Bravo"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 1,
    scope_mission_id: "mission-gold-b",
    source_pos: 2
  },
  %{
    seq: 1,
    key:
      "Cadence.Commanding.AuditSources.CommandEvents|mission-gold-b|commanding:command_group_event:gold-event-grp-gold-4-submitted|0",
    event: %{
      id: "commanding:command_group_event:gold-event-grp-gold-4-submitted",
      reason: nil,
      at: {:t, 24},
      action: "Submitted SET_MODE for 1 spacecraft",
      target: %{
        id: "grp-gold-4",
        label: "SET_MODE for 1 spacecraft",
        kind: "command_group"
      },
      kind: "commanding",
      mission: %{id: "mission-gold-b", name: "Bravo"},
      actor: %{id: "gold-kit", name: "Kit", kind: "user"}
    },
    mission_pos: 1,
    scope_mission_id: "mission-gold-b",
    source_pos: 2
  },
  %{
    seq: 2,
    key:
      "Cadence.Commanding.AuditSources.CommandEvents|mission-gold-b|commanding:command_group_cancel:grp-gold-4:expired|0",
    event: %{
      id: "commanding:command_group_cancel:grp-gold-4:expired",
      reason: nil,
      at: {:t, 27},
      action: "Canceled 1 uplink of SET_MODE for 1 spacecraft: they expired before release",
      target: %{
        id: "grp-gold-4",
        label: "SET_MODE for 1 spacecraft",
        kind: "command_group"
      },
      kind: "commanding",
      mission: %{id: "mission-gold-b", name: "Bravo"},
      actor: %{id: "cadence:expiry", name: "Cadence", kind: "service"}
    },
    mission_pos: 1,
    scope_mission_id: "mission-gold-b",
    source_pos: 2
  },
  %{
    seq: 0,
    key:
      "Cadence.Telemetry.AuditSources.AlarmEvents|mission-gold-b|alarms:alarm:ep-alarm-3:t33|0",
    event: %{
      id: "alarms:alarm:ep-alarm-3:t33",
      reason: nil,
      at: {:t, 33},
      action: "Acknowledged Bus voltage",
      target: %{id: "ep-alarm-3", label: "Bus voltage", kind: "alarm"},
      kind: "alarms",
      mission: %{id: "mission-gold-b", name: "Bravo"},
      actor: %{id: "gold-kit", name: "Kit", kind: "user"}
    },
    mission_pos: 1,
    scope_mission_id: "mission-gold-b",
    source_pos: 3
  },
  %{
    seq: 0,
    key:
      "Cadence.ContactPlanning.AuditSources.PlanEvents|mission-gold-b|contacts:contact_plan:plan-gold-2:t36|0",
    event: %{
      id: "contacts:contact_plan:plan-gold-2:t36",
      reason: "Fine",
      at: {:t, 36},
      action: "Approved contact plan v1",
      target: %{id: "plan-gold-2", label: "Contact plan", kind: "contact_plan"},
      kind: "contacts",
      mission: %{id: "mission-gold-b", name: "Bravo"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 1,
    scope_mission_id: "mission-gold-b",
    source_pos: 4
  },
  %{
    seq: 0,
    key:
      "Cadence.ContactPlanning.AuditSources.PolicyEvents|mission-gold-b|contacts:planning_policy:policy-gold-b:proposed:1|0",
    event: %{
      id: "contacts:planning_policy:policy-gold-b:proposed:1",
      reason: "Version 1 because",
      at: {:t, 37},
      action: "Proposed planning policy v1",
      target: %{
        id: "policy-gold-b",
        label: "Planning policy",
        kind: "planning_policy"
      },
      kind: "contacts",
      mission: %{id: "mission-gold-b", name: "Bravo"},
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 1,
    scope_mission_id: "mission-gold-b",
    source_pos: 5
  },
  %{
    seq: 0,
    key:
      "Cadence.Contacts.AuditSources.ContactEvents|mission-gold-b|contacts:contact_action:ca-gold-4|0",
    event: %{
      id: "contacts:contact_action:ca-gold-4",
      reason: "Rain",
      at: {:t, 44},
      action: "Canceled the contact",
      target: %{id: "sched-ca-gold-4", label: "Contact", kind: "contact"},
      kind: "contacts",
      mission: %{id: "mission-gold-b", name: "Bravo"},
      actor: %{id: "gold-kit", name: nil, kind: "user"}
    },
    mission_pos: 1,
    scope_mission_id: "mission-gold-b",
    source_pos: 6
  },
  %{
    seq: 0,
    key:
      "Cadence.Fleet.AuditSources.ModelEvents|mission-gold-b|config:mission_model_revision:model-gold-3:approved|0",
    event: %{
      id: "config:mission_model_revision:model-gold-3:approved",
      reason: nil,
      at: {:t, 10},
      action: "Approved a catalog revision (retroactive; not compared: no earlier configuration)",
      target: %{
        id: "model-gold-3",
        label: "a catalog revision",
        kind: "mission_model_revision"
      },
      kind: "config",
      mission: %{id: "mission-gold-b", name: "Bravo"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 1,
    scope_mission_id: "mission-gold-b",
    source_pos: 7
  },
  %{
    seq: 0,
    key:
      "Cadence.DataConnections.AuditSources.DataSourceEvents|mission-gold-b|data:data_source:ds-gold-b:t47|0",
    event: %{
      id: "data:data_source:ds-gold-b:t47",
      reason: nil,
      at: {:t, 47},
      action: "Enabled data source ds-gold-b",
      target: %{id: "ds-gold-b", label: "ds-gold-b", kind: "data_source"},
      kind: "data",
      mission: %{id: "mission-gold-b", name: "Bravo"},
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 1,
    scope_mission_id: "mission-gold-b",
    source_pos: 8
  },
  %{
    seq: 0,
    key: "Cadence.Fleet.AuditSources.RevisionEvents|mission-gold-c|config:revision:1:t57|0",
    event: %{
      id: "config:revision:1:t57",
      reason: "Configuration as of the start of the revision ledger",
      at: {:t, 57},
      action: "Applied r1 · 0 changes",
      target: %{id: "1", label: "r1", kind: "revision"},
      kind: "config",
      mission: %{id: "mission-gold-c", name: "Charlie"},
      actor: %{id: "cadence", name: "Cadence", kind: "system"}
    },
    mission_pos: 2,
    scope_mission_id: "mission-gold-c",
    source_pos: 0
  },
  %{
    seq: 0,
    key:
      "Cadence.Workspace.OrganizationAudit.SettingsEvents|mission-gold-c|config:settings:cadence.pass_review:t7|0",
    event: %{
      id: "config:settings:cadence.pass_review:t7",
      reason: nil,
      at: {:t, 7},
      action: "Changed Pass review settings",
      target: %{
        id: "cadence.pass_review",
        label: "Pass review",
        kind: "settings"
      },
      kind: "config",
      mission: %{id: "mission-gold-c", name: "Charlie"},
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 2,
    scope_mission_id: "mission-gold-c",
    source_pos: 1
  },
  %{
    seq: 0,
    key:
      "Cadence.Workspace.OrganizationAudit.DashboardConfigEvents|mission-gold-c|config:dashboard_config:operational_event:dashboard_config_change:gold-3|0",
    event: %{
      id: "config:dashboard_config:operational_event:dashboard_config_change:gold-3",
      reason: nil,
      at: {:t, 14},
      action: "Deleted snapshot of Thing 3",
      target: %{id: "thing-3", label: "Thing 3", kind: "thing"},
      kind: "config",
      mission: %{id: "mission-gold-c", name: "Charlie"},
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 2,
    scope_mission_id: "mission-gold-c",
    source_pos: 10
  },
  %{
    seq: 0,
    key:
      "Cadence.Workspace.OrganizationAudit.SettingsEvents||config:settings:cadence.governance:t3|0",
    event: %{
      id: "config:settings:cadence.governance:t3",
      reason: nil,
      at: {:t, 3},
      action:
        "Tightened approval (organization default): Applies without approval → Needs a second person's approval Changed on 2 missions to Needs a second person's approval: Alpha and Bravo.",
      target: %{id: "cadence.governance", label: "Governance", kind: "settings"},
      kind: "config",
      mission: nil,
      actor: %{id: "gold-mira", name: nil, kind: "user"},
      change: %{
        after: %{allow_override: true, approval_requirement: "independent"},
        missions: [
          %{
            id: "mission-gold-a",
            name: "Alpha",
            after: "independent",
            before: "direct"
          },
          %{
            id: "mission-gold-b",
            name: "Bravo",
            after: "independent",
            before: "direct"
          }
        ],
        before: %{allow_override: true, approval_requirement: "direct"}
      }
    },
    mission_pos: 1_000_000,
    scope_mission_id: nil,
    source_pos: 1
  },
  %{
    seq: 1,
    key:
      "Cadence.Workspace.OrganizationAudit.SettingsEvents||config:settings:cadence.governance:t2|0",
    event: %{
      id: "config:settings:cadence.governance:t2",
      reason: nil,
      at: {:t, 2},
      action: "Changed Governance settings (organization default)",
      target: %{id: "cadence.governance", label: "Governance", kind: "settings"},
      kind: "config",
      mission: nil,
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 1_000_000,
    scope_mission_id: nil,
    source_pos: 1
  },
  %{
    seq: 2,
    key:
      "Cadence.Workspace.OrganizationAudit.SettingsEvents||config:settings:cadence.pass_review:t1|0",
    event: %{
      id: "config:settings:cadence.pass_review:t1",
      reason: nil,
      at: {:t, 1},
      action: "Changed Pass review settings (organization default)",
      target: %{
        id: "cadence.pass_review",
        label: "Pass review",
        kind: "settings"
      },
      kind: "config",
      mission: nil,
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 1_000_000,
    scope_mission_id: nil,
    source_pos: 1
  },
  %{
    seq: 0,
    key: "Cadence.Workspace.OrganizationAudit.AccessEvents||access:member:gold-mira:t48|0",
    event: %{
      id: "access:member:gold-mira:t48",
      reason: nil,
      at: {:t, 48},
      action: "Joined as org admin",
      target: %{id: "gold-mira", label: "Mira K.", kind: "member"},
      kind: "access",
      mission: nil,
      actor: %{id: "gold-mira", name: "Mira K.", kind: "user"}
    },
    mission_pos: 1_000_000,
    scope_mission_id: nil,
    source_pos: 11
  },
  %{
    seq: 1,
    key: "Cadence.Workspace.OrganizationAudit.AccessEvents||access:member:gold-rae:t49|0",
    event: %{
      id: "access:member:gold-rae:t49",
      reason: nil,
      at: {:t, 49},
      action: "Joined as member",
      target: %{id: "gold-rae", label: "Rae Removed", kind: "member"},
      kind: "access",
      mission: nil,
      actor: %{id: "gold-rae", name: "Rae Removed", kind: "user"}
    },
    mission_pos: 1_000_000,
    scope_mission_id: nil,
    source_pos: 11
  },
  %{
    seq: 2,
    key: "Cadence.Workspace.OrganizationAudit.AccessEvents||access:member:gold-rae:t51|0",
    event: %{
      id: "access:member:gold-rae:t51",
      reason: nil,
      at: {:t, 51},
      action: "Removed Rae Removed from the organization",
      target: %{id: "gold-rae", label: "Rae Removed", kind: "member"},
      kind: "access",
      mission: nil,
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 1_000_000,
    scope_mission_id: nil,
    source_pos: 11
  },
  %{
    seq: 3,
    key: "Cadence.Workspace.OrganizationAudit.AccessEvents||access:member:gold-kit:t50|0",
    event: %{
      id: "access:member:gold-kit:t50",
      reason: nil,
      at: {:t, 50},
      action: "Joined as org admin",
      target: %{id: "gold-kit", label: "Kit", kind: "member"},
      kind: "access",
      mission: nil,
      actor: %{id: "gold-kit", name: "Kit", kind: "user"}
    },
    mission_pos: 1_000_000,
    scope_mission_id: nil,
    source_pos: 11
  },
  %{
    seq: 4,
    key: "Cadence.Workspace.OrganizationAudit.AccessEvents||access:member:gold-kit:t52|0",
    event: %{
      id: "access:member:gold-kit:t52",
      reason: nil,
      at: {:t, 52},
      action: "Changed Kit's role from member to org admin",
      target: %{id: "gold-kit", label: "Kit", kind: "member"},
      kind: "access",
      mission: nil,
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 1_000_000,
    scope_mission_id: nil,
    source_pos: 11
  },
  %{
    seq: 0,
    key: "Cadence.Workspace.OrganizationAudit.AccountEvents||account:<id 2>|0",
    event: %{
      id: "account:<id 2>",
      reason: nil,
      at: {:t, 53},
      action: "Changed their password",
      target: nil,
      kind: "account",
      mission: nil,
      actor: %{id: "gold-mira", name: nil, kind: "user"}
    },
    mission_pos: 1_000_000,
    scope_mission_id: nil,
    source_pos: 13
  },
  %{
    seq: 0,
    key: "Cadence.Workspace.OrganizationAudit.PlatformEvents||platform:<id 3>|0",
    event: %{
      id: "platform:<id 3>",
      reason: nil,
      at: {:t, 54},
      action: "Created organization Org gold",
      target: %{id: "org-gold", label: "Org gold", kind: "organization"},
      kind: "platform",
      organization: %{id: "org-gold", name: "org-gold"},
      mission: nil,
      actor: %{id: "gold-pat", name: nil, kind: "user"}
    },
    mission_pos: 1_000_000,
    scope_mission_id: nil,
    source_pos: 14
  }
]
