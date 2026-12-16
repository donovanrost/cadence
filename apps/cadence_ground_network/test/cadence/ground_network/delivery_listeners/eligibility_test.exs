defmodule Cadence.GroundNetwork.DeliveryListeners.EligibilityTest do
  use ExUnit.Case, async: true

  alias Cadence.GroundNetwork.DeliveryListeners.Eligibility

  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.{
    ListenerAuthorization,
    ListenerBinding,
    ListenerLeaf
  }

  alias Cadence.GroundNetwork.Comms.Contracts.ListenerTransport
  alias Cadence.GroundNetwork.ProviderDeliveryCredentials.Contracts.CredentialGeneration

  @now ~U[2026-12-13 12:00:00.000000Z]
  @ref "cred_1"

  defp listener(mode \\ :mtls),
    do: %ListenerBinding{
      organization_id: "org_1",
      mission_id: "mission_1",
      provider_id: "provider_1",
      delivery_binding_id: "transport_1",
      credential_ref: @ref,
      host: "127.0.0.1",
      port: 4100,
      mode: mode
    }

  defp transport(overrides \\ %{}) do
    {:ok,
     struct!(
       ListenerTransport,
       Map.merge(
         %{
           origin: "provider_managed",
           mission_provider_id: "provider_1",
           configuration: %{
             "delivery_auth" => "mtls",
             "delivery_credential_ref" => @ref,
             "host" => "127.0.0.1",
             "port" => 4100
           }
         },
         overrides
       )
     )}
  end

  defp configured(changes), do: transport(%{configuration: changes})

  defp generation(state, opts \\ []),
    do: %CredentialGeneration{
      fingerprint: Keyword.get(opts, :fingerprint, "aa"),
      generation: Keyword.get(opts, :generation, 1),
      state: state,
      expires_at: Keyword.get(opts, :expires_at, DateTime.add(@now, 1, :day)),
      overlap_ends_at: Keyword.get(opts, :overlap_ends_at)
    }

  defp evaluate(binding, transport, generations),
    do: Eligibility.evaluate(binding, transport, generations, @now)

  test "an mTLS binding bound to its transport is eligible with a leaf per generation" do
    generations =
      {:ok, [generation("current"), generation("revoked", fingerprint: "bb", generation: 2)]}

    assert %ListenerAuthorization{
             verdict: :eligible,
             organization_id: "org_1",
             mission_id: "mission_1",
             delivery_binding_id: "transport_1",
             credential_ref: @ref,
             issued_at: @now,
             lease_ms: 60_000,
             leaves: %{
               "aa" => %ListenerLeaf{state: :live, generation: 1, valid_until: valid_until},
               "bb" => %ListenerLeaf{state: :revoked, generation: 2, valid_until: nil}
             }
           } = evaluate(listener(), transport(), generations)

    assert valid_until == DateTime.add(@now, 1, :day)
  end

  test "an ended overlap bounds a previous generation and a missing bound makes it expire" do
    inside = DateTime.add(@now, 1, :hour)
    ended = DateTime.add(@now, -1, :second)

    leaves = fn generation ->
      %{leaves: %{"aa" => leaf}} = evaluate(listener(), transport(), {:ok, [generation]})
      leaf
    end

    assert %{state: :live, valid_until: ^inside} =
             leaves.(generation("previous", overlap_ends_at: inside))

    assert %{state: :live, valid_until: ^ended} =
             leaves.(generation("previous", overlap_ends_at: ended))

    assert %{state: :live, valid_until: nil} = leaves.(generation("previous"))
    assert %{state: :live, valid_until: nil} = leaves.(generation("retired"))
  end

  test "a binding that does not match its transport is wrong_binding with no leaves" do
    generations = {:ok, [generation("current")]}

    mismatches = [
      {:error, :wrong_binding},
      transport(%{origin: "operator"}),
      transport(%{mission_provider_id: "provider_2"}),
      configured(%{
        "delivery_auth" => "mtls",
        "delivery_credential_ref" => "cred_2",
        "host" => "127.0.0.1",
        "port" => 4100
      }),
      configured(%{
        "delivery_auth" => "mtls",
        "delivery_credential_ref" => @ref,
        "host" => "10.0.0.1",
        "port" => 4100
      }),
      configured(%{
        "delivery_auth" => "mtls",
        "delivery_credential_ref" => @ref,
        "host" => "127.0.0.1",
        "port" => 4101
      }),
      transport(%{configuration: "not a document"})
    ]

    for transport <- mismatches do
      assert %{verdict: {:ineligible, :wrong_binding}, leaves: leaves} =
               evaluate(listener(), transport, generations)

      assert leaves == %{}
    end
  end

  test "an mTLS binding whose credential is unavailable is wrong_binding" do
    for generations <- [{:error, :delivery_binding_unavailable}, nil] do
      assert %{verdict: {:ineligible, :wrong_binding}} =
               evaluate(listener(), transport(), generations)
    end
  end

  test "the other delivery mode is a mode mismatch, whatever else differs" do
    assert %{verdict: {:ineligible, :mode_mismatch}} =
             evaluate(listener(:mtls), configured(%{"host" => "10.0.0.1"}), nil)

    assert %{verdict: {:ineligible, :mode_mismatch}} =
             evaluate(listener(:mtls), configured(%{"delivery_auth" => "plaintext"}), nil)

    assert %{verdict: {:ineligible, :mode_mismatch}} =
             evaluate(listener(:plaintext), transport(), nil)
  end

  test "a plaintext binding is eligible with no leaves unless the transport asks for mTLS" do
    plaintext = listener(:plaintext)

    for config <- [%{}, %{"delivery_auth" => "plaintext"}, "not a document"] do
      assert %{verdict: :eligible, leaves: %{}} =
               evaluate(plaintext, transport(%{configuration: config}), nil)
    end

    assert %{verdict: {:ineligible, :wrong_binding}} =
             evaluate(plaintext, {:error, :wrong_binding}, nil)
  end

  test "the generations are read only for an mTLS binding bound to its transport" do
    assert Eligibility.reads_generations?(listener(), transport())
    refute Eligibility.reads_generations?(listener(), transport(%{origin: "operator"}))

    refute Eligibility.reads_generations?(
             listener(),
             configured(%{"delivery_auth" => "plaintext"})
           )

    refute Eligibility.reads_generations?(listener(), {:error, :wrong_binding})
    refute Eligibility.reads_generations?(listener(:plaintext), transport())
  end

  test "equal bases hash equal whenever they were issued, different leaves do not" do
    generations = {:ok, [generation("current")]}
    first = evaluate(listener(), transport(), generations)

    later =
      Eligibility.evaluate(listener(), transport(), generations, DateTime.add(@now, 30, :second))

    revoked = evaluate(listener(), transport(), {:ok, [generation("revoked")]})

    assert first.content_sha256 == later.content_sha256
    assert first.content_sha256 != revoked.content_sha256
  end
end
