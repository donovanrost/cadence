defmodule Cadence.Platform.PlatformAuditTest do
  @moduledoc """
  #1297: an effect whose platform audit entry can't be written is refused. `record_event/3`
  reports a failed write instead of hiding it as `:ok`, and `audited/4` commits an effect and its
  entry together or not at all.
  """
  use Cadence.DataCase, async: true

  @moduletag :capture_log

  alias Cadence.Platform.PlatformAudit
  alias Cadence.Platform.Repo

  # A failing audit write on demand: the constraint lives only in this test's sandbox transaction.
  defp refuse_audit_action(action) do
    Repo.query!("""
    ALTER TABLE platform.platform_events
      ADD CONSTRAINT test_refuse_#{action} CHECK (action <> '#{action}') NOT VALID
    """)
  end

  defp actions, do: Enum.map(PlatformAudit.list_events(), & &1.action)

  test "record_event writes the entry and answers :ok" do
    assert :ok = PlatformAudit.record_event("user_1297", "admin_mode_left", %{})
    assert "admin_mode_left" in actions()
  end

  test "record_event answers audit_unavailable when the entry can't be written" do
    refuse_audit_action("admin_mode_entered")

    assert {:error, :audit_unavailable} =
             PlatformAudit.record_event("user_1297", "admin_mode_entered", %{
               details: %{"expires_at" => "2026-12-22T00:00:00Z"}
             })

    refute "admin_mode_entered" in actions()
    # The caller's transaction is still usable after the failed write.
    assert :ok = PlatformAudit.record_event("user_1297", "admin_mode_left", %{})
  end

  test "audited commits the effect and its entry together" do
    effect = fn ->
      :ok = PlatformAudit.record_event("user_1297", "organization_created", %{})
      {:ok, %{id: "org_1297"}}
    end

    assert {:ok, %{id: "org_1297"}} =
             PlatformAudit.audited("user_1297", "invitation_created", effect, fn %{id: id} ->
               %{organization_id: nil, target: {"organization", id, nil}}
             end)

    assert "organization_created" in actions()
    assert "invitation_created" in actions()
  end

  test "audited rolls the effect back when its entry can't be written" do
    refuse_audit_action("invitation_created")

    effect = fn ->
      :ok = PlatformAudit.record_event("user_1297", "organization_created", %{})
      :ok
    end

    assert {:error, :audit_unavailable} =
             PlatformAudit.audited("user_1297", "invitation_created", effect, fn :ok -> %{} end)

    assert actions() == []
  end

  test "audited passes an effect's refusal back and records nothing" do
    assert {:invalid, %{"slug" => "taken"}} =
             PlatformAudit.audited(
               "user_1297",
               "organization_created",
               fn -> {:invalid, %{"slug" => "taken"}} end,
               fn _ -> %{} end
             )

    assert actions() == []
  end
end
