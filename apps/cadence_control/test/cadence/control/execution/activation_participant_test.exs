defmodule Cadence.Control.Execution.ActivationParticipantTest do
  use Cadence.DataCase, async: false

  alias Cadence.Control.Commanding.ActivationParticipant, as: Commanding
  alias Cadence.Control.Execution.ActivationParticipant, as: Contacts
  alias Cadence.Management.ActivationParticipants

  test "only the committed stage with a contacts impact kicks the scheduler; nothing else acts" do
    assert :ok =
             Contacts.after_activation("org", "mission", %{
               stage: :announced,
               impacts: [:contacts]
             })

    assert :ok =
             Contacts.after_activation("org", "mission", %{
               stage: :committed,
               impacts: [:generation]
             })

    assert :ok = Contacts.after_activation("org", "mission", %{stage: :converged})
  end

  test "a spacecraft nobody booked or commanded has the empty uses of both participants" do
    assert %{"sc-1" => %{reserved: false, booked_passes: 0, earliest_pass_at: nil}} =
             Contacts.uses("org", "mission", {:spacecraft, ["sc-1"]}, [])

    assert %{"sc-1" => %{commanded: false, waiting_requests: 0}} =
             Commanding.uses("org", "mission", {:spacecraft, ["sc-1"]}, [])

    assert Contacts.uses("org", "mission", {:scid, [1]}, []) == %{}
    assert Commanding.uses("org", "mission", {:transport, ["t"]}, []) == %{}
  end

  test "a transport's uses are complete whoever answers" do
    assert %{
             "t" => %{routes: %{count: 0}, booked_passes: %{count: 0}, listening_now: %{count: 0}}
           } =
             ActivationParticipants.uses("org", "mission", {:transport, ["t"]})
  end
end
