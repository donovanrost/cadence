defmodule Cadence.Platform.AttentionTest do
  use Cadence.DataCase, async: false

  alias Cadence.Platform.Accounts.Contracts.{OrganizationMembership, User}
  alias Cadence.Platform.Attention
  alias Cadence.Platform.Attention.Contracts.{Action, Issue, Query}
  alias Cadence.Platform.Auth.Contracts.Scope

  @org "org-attention"
  @mission "mission-attention"

  defmodule Ready do
    @moduledoc false
    @behaviour Cadence.Platform.Attention.Contracts.Source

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
    @behaviour Cadence.Platform.Attention.Contracts.Source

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
    @behaviour Cadence.Platform.Attention.Contracts.Source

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
    @behaviour Cadence.Platform.Attention.Contracts.Actor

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
    @behaviour Cadence.Platform.Attention.Contracts.Directory

    @impl true
    def names(_org, _mission, ids), do: Map.new(ids, &{&1, %{id: &1, name: "n-#{&1}", scid: 1}})

    @impl true
    def members(_org, _mission, ids),
      do: ids |> Enum.reject(&(&1 == "ghost")) |> Map.new(&{&1, %{id: &1, name: "n-#{&1}"}})
  end

  setup do
    previous =
      for key <- ~w(sources actors directory)a,
          do: {key, Application.get_env(:cadence_platform, :"attention_#{key}")}

    Application.put_env(:cadence_platform, :attention_sources, [Ready, Quiet])
    Application.put_env(:cadence_platform, :attention_actors, [Writer])
    Application.put_env(:cadence_platform, :attention_directory, Names)

    on_exit(fn ->
      for {key, value} <- previous do
        if value,
          do: Application.put_env(:cadence_platform, :"attention_#{key}", value),
          else: Application.delete_env(:cadence_platform, :"attention_#{key}")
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
             Attention.load(scope, @mission, now: now)

    assert [%{source: "ready", key: "k0", action: "ended"}] = resolved
    assert counts == %{open: 1, acknowledged: 0}
  end

  test "a source without counts or resolutions loads, adds its meta and has its craft named", %{
    scope: scope
  } do
    Application.put_env(:cadence_platform, :attention_sources, [Silent])

    assert {:ok, plain} = Attention.load(scope, @mission)
    assert plain.members == %{}
    assert plain.meta == %{stale_after_s: 900}
    assert plain.resolved == []
    assert %DateTime{} = plain.observed_at
    assert plain.counts == %{open: 0, acknowledged: 0}

    assert {:ok, named} = Attention.load(scope, @mission, members: true)
    assert Map.keys(named.members) == ["a", "b"]
    # "ghost" has no member, so it is not a craft of the P1 count.
    assert named.priorities == %{p1: 1, p2: 0, p3: 1, spacecraft_p1: 1}

    assert Attention.counts(@org, @mission) == %{open: 0, acknowledged: 0}
  end

  test "counts sum the sources; a superseded source drops out while its superseder is open" do
    assert Attention.counts(@org, @mission) == %{open: 1, acknowledged: 0}
  end

  test "for_passes keeps the issues of attached sources that match a pass", %{scope: scope} do
    assert {:ok, []} = Attention.for_passes(scope, @mission, [])

    assert {:ok, [%Issue{key: "k1"}]} =
             Attention.for_passes(scope, @mission, [%{id: "res-1", scheduled_contact_id: nil}])

    assert {:ok, []} =
             Attention.for_passes(scope, @mission, [%{id: "res-2", scheduled_contact_id: nil}])
  end

  test "act authorizes, finds the issue as it was, has the actor write and the source answer", %{
    scope: scope
  } do
    assert {:ok, %Issue{fields: %{action: :resolve, outcome: outcome}}} =
             Attention.act(:resolve, scope, @mission, "ready", "k1", %{reason: "seen"})

    assert %{key: "k1", input: %{reason: "seen"}, before: %Issue{key: "k1"}} = outcome
  end

  test "act errors: an unknown source, no actor, the actor's error through the source" do
    assert {:error, :attention_item_not_found} =
             Attention.act(:acknowledge, scope(), @mission, "nope", "k1", %{})

    assert {:error, :attention_item_not_found} =
             Attention.act(:acknowledge, scope(), @mission, "quiet", "k1", %{})

    assert {:error, {:unwrapped, :nope}} =
             Attention.act(:retry, scope(), @mission, "ready", "k1", %{})
  end

  test "which sources act, and what input an action takes" do
    assert Attention.acts?("ready")
    refute Attention.acts?("quiet")
    refute Attention.acts?("nope")
    refute Attention.acts?(nil)
    assert Attention.input_kind("ready", :resolve) == :reason
    assert Attention.input_kind("ready", :acknowledge) == :none
    assert Attention.input_kind("ready", :retry) == :unsupported
  end

  test "names come from the registered directory" do
    assert Attention.names(@org, @mission, []) == %{}

    assert %{"a" => %{name: "n-a"}} = Attention.names(@org, @mission, ["a", "a"])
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
