defmodule Cadence.Attention.IssuesTest do
  use Cadence.DataCase, async: false

  alias Cadence.Attention.Issues
  alias Cadence.Attention.Issues.Contracts.{Action, Issue, Query}
  alias Cadence.Platform.Accounts.Contracts.{OrganizationMembership, User}
  alias Cadence.Platform.Auth.Contracts.Scope

  @org "org-attention"
  @mission "mission-attention"

  defmodule Ready do
    @moduledoc false
    @behaviour Cadence.Attention.Issues.Contracts.Source

    @impl true
    def source, do: "ready"

    @impl true
    def actions, do: [%Action{name: :acknowledge}, %Action{name: :resolve, input: :reason}]

    @impl true
    def issues(%Query{} = query) do
      [
        %Issue{
          source: "ready",
          key: "k1",
          id: "attention:ready:k1",
          kind: :attention,
          priority: 2,
          state: :caution,
          cause_key: "ready:k1",
          pass_refs: %{reservation_id: "res-1", scheduled_contact_id: nil},
          fields: %{now: query.now}
        }
      ]
    end

    @impl true
    def counts(_org, _mission), do: %{open: 1, acknowledged: 0}

    @impl true
    def resolved_since(_org, _mission, _since),
      do: [%{id: "k0", source: "ready", resolved_by: "system", action: "ended", resolved_at: nil}]

    @impl true
    def pass_attached?, do: true

    @impl true
    def outcome(action, %Query{}, %Issue{} = before, outcome),
      do: {:ok, %Issue{before | fields: %{action: action, outcome: outcome}}}

    @impl true
    def issue(%Query{} = query, "k1"), do: hd(issues(query))
    def issue(_query, _key), do: nil

    @impl true
    def error(_action, _query, {:wrapped, reason}), do: {:unwrapped, reason}
    def error(_action, _query, reason), do: reason
  end

  defmodule Quiet do
    @moduledoc false
    @behaviour Cadence.Attention.Issues.Contracts.Source

    @impl true
    def source, do: "quiet"
    @impl true
    def actions, do: []
    @impl true
    def issues(_query), do: []
    @impl true
    def counts(_org, _mission), do: %{open: 2, acknowledged: 1}
    @impl true
    def resolved_since(_org, _mission, _since), do: []
    @impl true
    def superseded_by, do: ["ready"]
  end

  # A queue-style source: no counts, no resolutions, a meta and issues that name craft.
  defmodule Silent do
    @moduledoc false
    @behaviour Cadence.Attention.Issues.Contracts.Source

    @impl true
    def source, do: "silent"
    @impl true
    def actions, do: []

    @impl true
    def issues(_query) do
      [
        %Issue{
          source: "silent",
          key: "s1",
          id: "silent:s1",
          kind: :stale,
          priority: 1,
          state: :critical,
          spacecraft_ids: ["a", "ghost"]
        },
        %Issue{
          source: "silent",
          key: "s2",
          id: "silent:s2",
          kind: :stale,
          priority: 3,
          state: :off,
          spacecraft_ids: ["b"],
          acknowledged?: true
        }
      ]
    end

    @impl true
    def meta(_query), do: %{stale_after_s: 900}
  end

  defmodule Writer do
    @moduledoc false
    @behaviour Cadence.Attention.Issues.Contracts.Actor

    @impl true
    def sources, do: ["ready"]

    @impl true
    def act(:retry, "ready", _scope, _mission, _key, _input, _before),
      do: {:error, {:wrapped, :nope}}

    def act(action, "ready", _scope, _mission, key, input, before),
      do: {:ok, %{action: action, key: key, input: input, before: before}}
  end

  defmodule Names do
    @moduledoc false
    @behaviour Cadence.Attention.Issues.Contracts.Directory

    @impl true
    def names(_org, _mission, ids), do: Map.new(ids, &{&1, %{id: &1, name: "n-#{&1}", scid: 1}})

    @impl true
    def members(_org, _mission, ids),
      do: ids |> Enum.reject(&(&1 == "ghost")) |> Map.new(&{&1, %{id: &1, name: "n-#{&1}"}})
  end

  # `issues/1` raises; its count does not need it. It reads through the load's memo as its
  # `issues` and `meta` would, once.
  defmodule Broken do
    @moduledoc false
    @behaviour Cadence.Attention.Issues.Contracts.Source

    @impl true
    def source, do: "broken"
    @impl true
    def actions, do: []
    @impl true
    def issues(_query), do: raise("source is down")
    @impl true
    def counts(_org, _mission), do: %{open: 3, acknowledged: 1}
  end

  # Runs out of its own time.
  defmodule Hangs do
    @moduledoc false
    @behaviour Cadence.Attention.Issues.Contracts.Source

    @impl true
    def source, do: "hangs"
    @impl true
    def actions, do: []
    @impl true
    def timeout_ms, do: 20

    @impl true
    def issues(_query) do
      receive do
        :never -> []
      end
    end
  end

  # Counts each of its callbacks in the pid the test names, and shares one memoized read with
  # `Twin`, whichever runs first.
  defmodule Counted do
    @moduledoc false
    @behaviour Cadence.Attention.Issues.Contracts.Source

    alias Cadence.Platform.ReadMemo

    @impl true
    def source, do: "counted"
    @impl true
    def actions, do: []

    @impl true
    def issues(_query) do
      note(:issues)
      shared()
      []
    end

    @impl true
    def resolved(_query, _since) do
      note(:resolved)
      []
    end

    @impl true
    def meta(_query) do
      note(:meta)
      %{}
    end

    @impl true
    def counts(_org, _mission) do
      note(:counts)
      shared()
      %{open: 0, acknowledged: 0}
    end

    def shared do
      ReadMemo.fetch(:fleet, fn ->
        note(:fleet_read)
        {:ok, :rows}
      end)
    end

    defp note(callback) do
      case Application.get_env(:cadence_attention, :issues_test_probe) do
        nil -> :ok
        probe -> send(probe, {:called, callback})
      end
    end
  end

  defmodule Twin do
    @moduledoc false
    @behaviour Cadence.Attention.Issues.Contracts.Source

    @impl true
    def source, do: "twin"
    @impl true
    def actions, do: []

    @impl true
    def issues(_query) do
      Counted.shared()
      []
    end

    @impl true
    def counts(_org, _mission) do
      Counted.shared()
      %{open: 0, acknowledged: 0}
    end
  end

  setup do
    previous =
      for key <- ~w(sources actors directory)a,
          do: {key, Application.get_env(:cadence_attention, :"attention_#{key}")}

    Application.put_env(:cadence_attention, :attention_sources, [Ready, Quiet])
    Application.put_env(:cadence_attention, :attention_actors, [Writer])
    Application.put_env(:cadence_attention, :attention_directory, Names)

    on_exit(fn ->
      for {key, value} <- previous do
        if value,
          do: Application.put_env(:cadence_attention, :"attention_#{key}", value),
          else: Application.delete_env(:cadence_attention, :"attention_#{key}")
      end
    end)

    persist_mission_scope(@org, @mission)
    %{scope: scope()}
  end

  test "load merges every source's issues and resolutions under one now", %{scope: scope} do
    now = ~U[2026-12-15 12:00:00Z]

    assert {:ok,
            %{
              issues: [%Issue{id: "attention:ready:k1", fields: %{now: ^now}}],
              resolved: resolved,
              counts: counts
            }} =
             Issues.load(scope, @mission, now: now)

    assert [%{source: "ready", key: "k0", action: "ended"}] = resolved
    assert counts == %{open: 1, acknowledged: 0}
  end

  test "a source without counts or resolutions loads, adds its meta and has its craft named", %{
    scope: scope
  } do
    Application.put_env(:cadence_attention, :attention_sources, [Silent])

    assert {:ok, plain} = Issues.load(scope, @mission)
    assert plain.members == %{}
    assert plain.meta == %{stale_after_s: 900}
    assert plain.resolved == []
    assert %DateTime{} = plain.observed_at
    assert plain.counts == %{open: 0, acknowledged: 0}

    assert {:ok, named} = Issues.load(scope, @mission, members: true)
    assert Map.keys(named.members) == ["a", "b"]
    # "ghost" has no member, so it is not a craft of the P1 count.
    assert named.priorities == %{p1: 1, p2: 0, p3: 1, spacecraft_p1: 1}

    assert Issues.counts(@org, @mission) == %{open: 0, acknowledged: 0, degraded: []}
  end

  test "each source is read once per load: its issues, resolutions and meta, one fleet read for all" do
    Application.put_env(:cadence_attention, :issues_test_probe, self())
    on_exit(fn -> Application.delete_env(:cadence_attention, :issues_test_probe) end)
    Application.put_env(:cadence_attention, :attention_sources, [Counted, Twin])

    assert {:ok, %{degraded: []}} = Issues.load(scope(), @mission)

    assert_received {:called, :issues}
    assert_received {:called, :resolved}
    assert_received {:called, :meta}
    assert_received {:called, :fleet_read}
    refute_received {:called, _anything}
  end

  test "the merged queue does not depend on the order the sources are registered or finish", %{
    scope: scope
  } do
    Application.put_env(:cadence_attention, :attention_sources, [Ready, Silent, Quiet])
    assert {:ok, forward} = Issues.load(scope, @mission, now: ~U[2026-12-15 12:00:00Z])

    Application.put_env(:cadence_attention, :attention_sources, [Quiet, Silent, Ready])
    assert {:ok, reversed} = Issues.load(scope, @mission, now: ~U[2026-12-15 12:00:00Z])

    assert Enum.map(forward.issues, & &1.id) == Enum.map(reversed.issues, & &1.id)
    assert forward.counts == reversed.counts
  end

  test "counts never build the issues of a source, and a counting source that is down is named" do
    Application.put_env(:cadence_attention, :issues_test_probe, self())
    on_exit(fn -> Application.delete_env(:cadence_attention, :issues_test_probe) end)
    Application.put_env(:cadence_attention, :attention_sources, [Broken, Counted])

    assert Issues.counts(@org, @mission) == %{open: 3, acknowledged: 1, degraded: []}
    assert_received {:called, :counts}
    refute_received {:called, :issues}
  end

  test "a source that raises or runs out of time gives a partial queue that names it", %{
    scope: scope
  } do
    Application.put_env(:cadence_attention, :attention_sources, [Ready, Broken, Hangs, Quiet])

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert {:ok, loaded} = Issues.load(scope, @mission)
        assert [%Issue{key: "k1"}] = loaded.issues

        assert loaded.degraded == [
                 %{source: "broken", reason: :failed},
                 %{source: "hangs", reason: :timeout}
               ]
      end)

    assert log =~ "attention source broken failed"
  end

  test "counts sum the sources; a superseded source drops out while its superseder is open" do
    assert Issues.counts(@org, @mission) == %{open: 1, acknowledged: 0, degraded: []}
  end

  test "for_passes keeps the issues of attached sources that match a pass", %{scope: scope} do
    assert {:ok, []} = Issues.for_passes(scope, @mission, [])

    assert {:ok, [%Issue{key: "k1"}]} =
             Issues.for_passes(scope, @mission, [%{id: "res-1", scheduled_contact_id: nil}])

    assert {:ok, []} =
             Issues.for_passes(scope, @mission, [%{id: "res-2", scheduled_contact_id: nil}])
  end

  test "act authorizes, finds the issue as it was, has the actor write and the source answer", %{
    scope: scope
  } do
    assert {:ok, %Issue{fields: %{action: :resolve, outcome: outcome}}} =
             Issues.act(:resolve, scope, @mission, "ready", "k1", %{reason: "seen"})

    assert %{key: "k1", input: %{reason: "seen"}, before: %Issue{key: "k1"}} = outcome
  end

  test "act errors: an unknown source, no actor, the actor's error through the source" do
    assert {:error, :attention_item_not_found} =
             Issues.act(:acknowledge, scope(), @mission, "nope", "k1", %{})

    assert {:error, :attention_item_not_found} =
             Issues.act(:acknowledge, scope(), @mission, "quiet", "k1", %{})

    assert {:error, {:unwrapped, :nope}} =
             Issues.act(:retry, scope(), @mission, "ready", "k1", %{})
  end

  test "which sources act, and what input an action takes" do
    assert Issues.acts?("ready")
    refute Issues.acts?("quiet")
    refute Issues.acts?("nope")
    refute Issues.acts?(nil)
    assert Issues.input_kind("ready", :resolve) == :reason
    assert Issues.input_kind("ready", :acknowledge) == :none
    assert Issues.input_kind("ready", :retry) == :unsupported
  end

  test "names come from the registered directory" do
    assert Issues.names(@org, @mission, []) == %{}

    assert %{"a" => %{name: "n-a"}} = Issues.names(@org, @mission, ["a", "a"])
  end

  defp scope do
    user =
      User.new(%{user_id: "user-attention", email: "a@example.com", display_name: "Attender"})

    membership =
      OrganizationMembership.new(%{
        organization_membership_id: "membership-attention",
        user_id: user.user_id,
        organization_id: @org,
        lifecycle_state: :active,
        role: :member
      })

    Scope.new(%{
      user: user,
      organization_id: @org,
      organization: nil,
      organization_membership: membership
    })
  end
end
