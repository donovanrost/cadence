defmodule Cadence.Management.Catalog.ActorTest do
  # lead 11-17 (import actor, a + b + c): an import names who ran it, the catalog read names it
  # whichever path recorded it, and no path can store an empty importer again.
  use Cadence.DataCase, async: false

  alias Cadence.Management.Catalog
  alias Cadence.Management.Catalog.Actor
  alias Cadence.Management.Catalog.Contracts.Artifact
  alias Cadence.Platform.Accounts.Contracts.User
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Reads.CatalogOverview

  setup do
    id = Integer.to_string(System.unique_integer([:positive]))
    org = "org-catalog-actor-" <> id
    mission = "mission-catalog-actor-" <> id
    persist_mission_scope(org, mission)
    %{org: org, mission: mission}
  end

  test "people, services and Cadence itself, never with a bare id" do
    user = %Scope{
      actor_kind: :user,
      user: User.new(%{user_id: "u-1", email: "u@example.test", display_name: "Una"})
    }

    service = %Scope{
      actor_kind: :service,
      service_identity: %{service_identity_id: "svc-1", display_name: "Pipeline"}
    }

    # #471: no email is stored (ca-security's P1 on #462).
    assert {:ok, %{"actor_kind" => "user", "user_id" => "u-1", "name" => "Una"} = person} =
             Actor.from_scope(user)

    refute Map.has_key?(person, "email")

    assert {:ok,
            %{"actor_kind" => "service", "service_identity_id" => "svc-1", "name" => "Pipeline"}} =
             Actor.from_scope(service)

    # #513: a system actor names the person who ran it.
    assert %{
             "actor_kind" => "system",
             "system_id" => "seed:x",
             "name" => "X seed",
             "run_by" => "u-runner"
           } = system = Actor.system("seed:x", "X seed", "u-runner")

    assert :ok = Actor.recorded(system)

    # A system actor recorded without who ran it is refused (#513: nobody accountable).
    assert {:error, :catalog_import_actor_required} =
             Actor.recorded(%{"actor_kind" => "system", "system_id" => "seed:x", "name" => "X"})

    for {:ok, actor} <- [Actor.from_scope(user), Actor.from_scope(service), {:ok, system}],
        do: refute(Map.has_key?(actor, "id"))

    assert {:error, :catalog_import_actor_required} = Actor.from_scope(%Scope{actor_kind: :user})
  end

  test "an import that names no one is refused before anything is stored", ctx do
    {:ok, database} =
      Catalog.create_database(ctx.org, ctx.mission, %{
        name: "Bus",
        catalog_family: :combined,
        default_importer_key: "cadence_yaml"
      })

    artifact = artifact(ctx, database.catalog_database_id, %{})

    for requested_by <- [nil, %{}, %{"actor_kind" => "user"}, %{"id" => "someone"}] do
      opts = if requested_by, do: [requested_by: requested_by], else: []

      assert {:error, :catalog_import_actor_required} =
               Catalog.start_revision_import(
                 ctx.org,
                 ctx.mission,
                 database.catalog_database_id,
                 artifact,
                 "cadence_yaml",
                 opts
               )
    end

    assert Catalog.list_artifacts(ctx.org, ctx.mission) == []

    {:ok, persisted} = Catalog.persist_artifact(ctx.org, artifact)

    assert {:error, :catalog_import_actor_required} =
             Catalog.start_import_run(ctx.org, ctx.mission, persisted.artifact_id, "cadence_yaml")

    assert Catalog.list_import_runs(ctx.org, ctx.mission) == []
  end

  # #366 (mms-security, #146's rule; replaces lead 11-17's stored-name reading): the read names
  # the actor the REST API recorded by who they are now, never by the name or email stored with
  # it. A person is named only as an active member of the organization; a service only when it
  # belongs to it. Here neither exists in the organization, so both read with no name.
  test "the catalog read never sends a stored actor's email or name", ctx do
    rest_user = %{"actor_kind" => "user", "user_id" => "u-2", "user_email" => "rest@example.test"}

    rest_service = %{
      "actor_kind" => "service",
      "service_identity_id" => "svc-2",
      "service_identity_display_name" => "Uploader"
    }

    for {uploaded_by, expected} <- [
          {rest_user, %{kind: "user", name: nil, run_by: nil}},
          {rest_service, %{kind: "service", name: nil, run_by: nil}},
          {%{"user_display_name" => "", "user_email" => "e@example.test"}, nil}
        ] do
      {:ok, artifact} = Catalog.persist_artifact(ctx.org, artifact(ctx, nil, uploaded_by))

      assert {:ok, %{artifact: %{uploaded_by: ^expected}} = read} =
               CatalogOverview.artifact(ctx.org, ctx.mission, artifact.artifact_id)

      refute inspect(read) =~ "example.test"
    end

    {:ok, artifact} = Catalog.persist_artifact(ctx.org, artifact(ctx, nil, %{}))

    assert {:ok, %{artifact: %{uploaded_by: nil}}} =
             CatalogOverview.artifact(ctx.org, ctx.mission, artifact.artifact_id)
  end

  defp artifact(ctx, database_id, uploaded_by) do
    Artifact.new(%{
      mission_id: ctx.mission,
      catalog_database_id: database_id,
      catalog_family: :combined,
      artifact_name: "bus-#{System.unique_integer([:positive])}.yaml",
      format_key: "cadence_yaml",
      media_type: "application/yaml",
      source_artifact: "packets: []\ncommands: []\n",
      uploaded_by: uploaded_by
    })
  end
end
