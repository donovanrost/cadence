import Config

# This app's configuration: Platform's, the Mission runtime's, then the Data layer's own
# (`layer.exs`). A file can be imported once per load (DEC-AM-2), which is why the layer's keys are
# in their own file: a project that runs several layers imports Platform's once and each layer's
# `layer.exs`.
import_config "../../cadence_platform/config/config.exs"
import_config "../../cadence_mission_runtime/config/layer.exs"
import_config "../../cadence_data_connections/config/layer.exs"
import_config "layer.exs"
