defmodule Cadence.Control.Commanding.ReleaseTargetContactTest do
  @moduledoc "#38: a contact counts for a target only when every endpoint it serves is the target's."
  use ExUnit.Case, async: true

  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.Control.Commanding.ReleaseTargetGuard

  defp contact(refs),
    do: %RealizedContact{realized_contact_id: "rc-1", source_endpoint_refs: refs}

  test "serving only the target is ok; any other endpoint, an unknown one or none refuses" do
    owners = %{"e1" => "sc-1", "e1b" => "sc-1", "e2" => "sc-2"}

    assert :ok = ReleaseTargetGuard.contact_owned("sc-1", contact(["e1", "e1b"]), owners)

    refused = {:error, {:release_contact_not_target_spacecraft, "rc-1"}}
    assert refused == ReleaseTargetGuard.contact_owned("sc-1", contact(["e1", "e2"]), owners)
    assert refused == ReleaseTargetGuard.contact_owned("sc-1", contact(["e1", "nope"]), owners)
    assert refused == ReleaseTargetGuard.contact_owned("sc-1", contact([]), owners)
  end
end
