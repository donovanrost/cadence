defmodule Cadence.DataConnections.DataSourceCredentials.SecretCompatibilityTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Flight.DataSources.ResolvedSourceCredential

  alias Cadence.DataConnections.DataSourceCredentials.{
    EnvMaterialResolver,
    SecretMaterialResolver
  }

  alias Cadence.Platform.Secrets.MaterialPolicy

  @organization_id "org-source-credentials"
  @mission_id "mission-source-credentials"
  @credentials_ref "secret://org-source-credentials/dashboard/customer-rehearsal-questdb"
  @data_source_id "customer-rehearsal-questdb"

  @credential %ResolvedSourceCredential{
    credentials_ref: @credentials_ref,
    organization_id: @organization_id,
    mission_id: @mission_id,
    data_source_id: @data_source_id,
    owner: :customer,
    kind: :byo_tsdb_connection,
    provider: "questdb",
    status: :active,
    credential_version: 1,
    current_event_id: "source-credential-event-1",
    metadata: %{"endpoint_ref" => "endpoint://customer/rehearsal"}
  }

  test "secret material resolver translates dashboard backend options and allow-list" do
    parent = self()

    backend = fn credential, opts ->
      send(parent, {:secret_backend_called, credential, opts})

      {:ok,
       %{
         "http_endpoint" => "https://customer-questdb.example.test",
         "username" => "quest-user",
         "password" => "quest-password",
         "headers" => %{"x-cadence-tenant" => @organization_id},
         "unused_material" => "ignored"
       }}
    end

    assert {:ok, material} =
             SecretMaterialResolver.resolve(@credential,
               credential_secret_backend: backend,
               organization_id: @organization_id,
               dashboard_option: :preserved
             )

    assert material == %{
             http_endpoint: "https://customer-questdb.example.test",
             username: "quest-user",
             password: "quest-password",
             headers: [{"x-cadence-tenant", @organization_id}]
           }

    assert_receive {:secret_backend_called, %ResolvedSourceCredential{} = credential,
                    resolver_opts}

    assert credential == @credential
    assert Keyword.fetch!(resolver_opts, :credential_secret_backend) == backend
    assert Keyword.fetch!(resolver_opts, :secret_backend) == backend

    assert Keyword.fetch!(resolver_opts, :allowed_material_keys) ==
             MaterialPolicy.dashboard_keys()

    refute Keyword.fetch!(resolver_opts, :sanitize_secret_errors?)
    assert Keyword.fetch!(resolver_opts, :dashboard_option) == :preserved
  end

  test "environment resolver accepts dashboard profile options without global state" do
    profiles = %{
      @credentials_ref => %{
        # A configured profile names its organization: one without an owner serves
        # only platform sources, so this organization's credential would be refused.
        "organization_id" => @organization_id,
        "http_endpoint_env" => "CADENCE_TEST_BYO_HTTP_ENDPOINT",
        "username_env" => "CADENCE_TEST_BYO_USERNAME",
        "password_env" => "CADENCE_TEST_BYO_PASSWORD",
        "headers_env" => %{"x-cadence-tenant" => "CADENCE_TEST_BYO_TENANT"}
      }
    }

    env_reader = fn
      "CADENCE_TEST_BYO_HTTP_ENDPOINT" -> "https://customer-questdb.example.test"
      "CADENCE_TEST_BYO_USERNAME" -> "quest-user"
      "CADENCE_TEST_BYO_PASSWORD" -> "quest-password"
      "CADENCE_TEST_BYO_TENANT" -> @organization_id
      _env_var -> nil
    end

    assert {:ok, material} =
             EnvMaterialResolver.resolve(@credential,
               env_material_profiles: profiles,
               env_reader: env_reader
             )

    assert material == %{
             http_endpoint: "https://customer-questdb.example.test",
             username: "quest-user",
             password: "quest-password",
             headers: [{"x-cadence-tenant", @organization_id}]
           }
  end
end
