import Config

# This app's configuration: Platform's, the areas below (the Mission runtime, Data connections, Models,
# Fleet) and Telemetry's, whose runtime its tests drive, then the Data layer's own
# (`layer.exs`). A file can be imported once per load (DEC-AM-2), which is why the layer's keys are
# in their own file: a project that runs several layers imports Platform's once and each layer's
# `layer.exs`.
import_config "../../cadence_platform/config/config.exs"
import_config "../../cadence_mission_runtime/config/layer.exs"
import_config "../../cadence_data_connections/config/layer.exs"
import_config "../../cadence_models/config/layer.exs"
import_config "../../cadence_fleet/config/layer.exs"
import_config "../../cadence_telemetry/config/layer.exs"
import_config "layer.exs"
