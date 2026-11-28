defmodule Cadence.SemanticRuntime.State do
  @moduledoc """
  Deterministic partition-local state for semantic execution. It is what a semantic snapshot holds
  (DECISIONS #94/#96): latest values, algorithm memory, monitoring state, and the timers' cursors
  (`timer_cursors`: a timer's key => when it last fired).

  `fingerprints` names the definitions the entries were evolved under (`Carry`), so a partition
  under a new runtime basis keeps exactly the entries whose identity did not change.

  `applied_through` (journal stream id => offset): every frame of that stream that starts before the
  offset is in the state, packets completed in it included. It is what a recovery skips on replay,
  and it is NOT the stream's resume offset: that is where the decoder must start again (the start
  of the earliest incomplete frame or packet), which can be far earlier than packets already
  completed and applied after it (a frame holding a whole packet and the start of another; one
  virtual channel complete while another is partial). Skipping from the resume offset would apply
  those twice. A snapshot written before this field has none, and recovers with the resume offset.
  """

  defstruct latest: %{},
            algorithm_state: %{},
            monitoring_state: %{},
            timer_cursors: %{},
            fingerprints: %{},
            applied_through: %{},
            sequence: 0
end
