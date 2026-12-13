defmodule Cadence.Platform.OperationalEvents.Contracts.Vocabulary do
  @moduledoc """
  What a plane registers with the operational event store.

  The store keeps events opaquely: it names no plane module and no flight fact. A plane that writes
  operational events implements this behaviour on the module that builds them, and the composition
  root lists that module under `config :cadence_platform, :operational_event_vocabularies`.

    * `kinds/0` declares every event kind the module's plane writes **with its retention**: the name
      of a retention class (declared by `retention_classes/0`, in this or another vocabulary) or
      `:kept`, meaning audit and timeline history kept until its owner sets days. A kind cannot be
      registered without that decision.
    * `subject_kinds/0` and `source_record_kinds/0` declare the closed sets an event's `subject.kind`
      and `causality.source_record_kind` may take.
    * `retention_classes/0` declares the retention classes this vocabulary owns. A class is named by
      its settings key (`operational_event_<name>_days`); `floor_window?` keeps its default at least as
      long as the longest capped read (`Cadence.Platform.OperationalEvents.max_read_window_days/0`);
      `keep_newest_per_subject?` keeps the newest event of each subject with no age limit.

  Only `kinds/0` is required.

  Inversion (DEC-SP-4): config :cadence_platform, :operational_event_vocabularies
  """

  @type kind_spec :: %{kind: atom(), retention: atom()}
  @type retention_class :: %{
          required(:name) => atom(),
          optional(:floor_window?) => boolean(),
          optional(:keep_newest_per_subject?) => boolean()
        }

  @callback kinds() :: [kind_spec()]
  @callback subject_kinds() :: [atom()]
  @callback source_record_kinds() :: [atom()]
  @callback retention_classes() :: [retention_class()]

  @optional_callbacks subject_kinds: 0, source_record_kinds: 0, retention_classes: 0
end
