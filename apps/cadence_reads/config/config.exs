import Config

# This app's configuration: Platform's, then each layer below Reads, then Reads' own (`layer.exs`).
# A file can be imported once per load (DEC-AM-2), which is why a layer's keys are in their own
# file: a project that runs several layers imports Platform's once and each layer's `layer.exs`.
# Reads runs on Data, Management and Control, so a project that runs it alone imports their
# `layer.exs` between Platform's config and its own.
import_config "../../cadence_platform/config/config.exs"
import_config "../../cadence_mission_runtime/config/layer.exs"
import_config "../../cadence_data/config/layer.exs"
import_config "../../cadence_models/config/layer.exs"
import_config "../../cadence_fleet/config/layer.exs"
import_config "../../cadence_data_connections/config/layer.exs"
import_config "../../cadence_ground_network/config/layer.exs"
import_config "../../cadence_contacts/config/layer.exs"
import_config "../../cadence_contact_planning/config/layer.exs"
import_config "../../cadence_telemetry/config/layer.exs"
import_config "../../cadence_commanding/config/layer.exs"
import_config "../../cadence_workspace/config/layer.exs"
import_config "../../cadence_management/config/layer.exs"
import_config "../../cadence_control/config/layer.exs"
import_config "layer.exs"
