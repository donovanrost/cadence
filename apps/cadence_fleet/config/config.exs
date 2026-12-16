import Config

# This app's configuration: Platform's, the Models area's, then the Fleet area's own (`layer.exs`).
# A file can be imported once per load (DEC-AM-2), which is why the area's keys are in their own
# file: a project that runs several areas imports Platform's once and each area's `layer.exs`.
import_config "../../cadence_platform/config/config.exs"
import_config "../../cadence_models/config/layer.exs"
import_config "layer.exs"
