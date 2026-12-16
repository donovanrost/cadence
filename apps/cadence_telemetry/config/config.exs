import Config

# This app's configuration: Platform's, the areas below it (the Mission runtime, Models, Fleet and
# Data connections), then the Telemetry area's own (`layer.exs`). A file can be imported once per
# load (DEC-AM-2), which is why the area's keys are in their own file.
import_config "../../cadence_platform/config/config.exs"
import_config "../../cadence_mission_runtime/config/layer.exs"
import_config "../../cadence_models/config/layer.exs"
import_config "../../cadence_fleet/config/layer.exs"
import_config "../../cadence_data_connections/config/layer.exs"
import_config "layer.exs"
