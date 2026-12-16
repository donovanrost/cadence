defmodule Cadence.GroundNetwork.LinkProfiles do
  @moduledoc """
  The authored half of contacts: provider and transport profiles, path templates and link
  assignments, with their versions.

  Control reads what is authored here when it books and runs a contact; it never edits it.
  """

  alias Cadence.GroundNetwork.LinkProfiles.Contracts.LinkAssignment
  alias Cadence.GroundNetwork.LinkProfiles.Contracts.Path
  alias Cadence.GroundNetwork.LinkProfiles.Contracts.PathTemplate
  alias Cadence.GroundNetwork.LinkProfiles.Contracts.ProviderProfile
  alias Cadence.GroundNetwork.LinkProfiles.Contracts.TransportProfile
  alias Cadence.GroundNetwork.LinkProfiles.LinkAssignmentStore
  alias Cadence.GroundNetwork.LinkProfiles.PathTemplateStore
  alias Cadence.GroundNetwork.LinkProfiles.PathTemplateStore.VersionedReferences
  alias Cadence.GroundNetwork.LinkProfiles.ProfileStore

  @spec persist_provider_profile(binary(), ProviderProfile.t()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def persist_provider_profile(organization_id, %ProviderProfile{} = provider_profile)
      when is_binary(organization_id) do
    ProfileStore.persist_provider_profile(organization_id, provider_profile)
  end

  @spec fetch_link_assignment(binary(), binary(), binary()) ::
          {:ok, LinkAssignment.t()} | {:error, term()}
  def fetch_link_assignment(organization_id, mission_id, link_assignment_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(link_assignment_id) do
    LinkAssignmentStore.fetch(organization_id, mission_id, link_assignment_id)
  end

  @spec fetch_link_assignment(binary(), binary()) ::
          {:ok, LinkAssignment.t()} | {:error, term()}
  def fetch_link_assignment(mission_id, link_assignment_id)
      when is_binary(mission_id) and is_binary(link_assignment_id) do
    LinkAssignmentStore.fetch(mission_id, link_assignment_id)
  end

  @spec persist_provider_profile(ProviderProfile.t()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def persist_provider_profile(%ProviderProfile{} = provider_profile) do
    ProfileStore.persist_provider_profile(provider_profile)
  end

  @spec fetch_provider_profile(binary(), binary()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def fetch_provider_profile(mission_id, provider_profile_id)
      when is_binary(mission_id) and is_binary(provider_profile_id) do
    ProfileStore.fetch_provider_profile(mission_id, provider_profile_id)
  end

  @spec fetch_provider_profile(binary(), binary(), binary()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def fetch_provider_profile(organization_id, mission_id, provider_profile_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(provider_profile_id) do
    ProfileStore.fetch_provider_profile(organization_id, mission_id, provider_profile_id)
  end

  @spec fetch_provider_profile_version(binary(), binary(), pos_integer()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def fetch_provider_profile_version(mission_id, provider_profile_id, version)
      when is_binary(mission_id) and is_binary(provider_profile_id) and is_integer(version) and
             version > 0 do
    ProfileStore.fetch_provider_profile_version(mission_id, provider_profile_id, version)
  end

  @spec fetch_provider_profile_version(binary(), binary(), binary(), pos_integer()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def fetch_provider_profile_version(organization_id, mission_id, provider_profile_id, version)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(provider_profile_id) and is_integer(version) and version > 0 do
    ProfileStore.fetch_provider_profile_version(
      organization_id,
      mission_id,
      provider_profile_id,
      version
    )
  end

  @spec version_provider_profile(binary(), binary(), binary(), map()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def version_provider_profile(organization_id, mission_id, provider_profile_id, attrs)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(provider_profile_id) and is_map(attrs) do
    ProfileStore.version_provider_profile(organization_id, mission_id, provider_profile_id, attrs)
  end

  @spec persist_transport_profile(binary(), TransportProfile.t()) ::
          {:ok, TransportProfile.t()} | {:error, term()}
  def persist_transport_profile(organization_id, %TransportProfile{} = transport_profile)
      when is_binary(organization_id) do
    ProfileStore.persist_transport_profile(organization_id, transport_profile)
  end

  @spec persist_transport_profile(TransportProfile.t()) ::
          {:ok, TransportProfile.t()} | {:error, term()}
  def persist_transport_profile(%TransportProfile{} = transport_profile) do
    ProfileStore.persist_transport_profile(transport_profile)
  end

  @spec fetch_transport_profile(binary(), binary()) ::
          {:ok, TransportProfile.t()} | {:error, term()}
  def fetch_transport_profile(mission_id, transport_profile_id)
      when is_binary(mission_id) and is_binary(transport_profile_id) do
    ProfileStore.fetch_transport_profile(mission_id, transport_profile_id)
  end

  @spec fetch_transport_profile(binary(), binary(), binary()) ::
          {:ok, TransportProfile.t()} | {:error, term()}
  def fetch_transport_profile(organization_id, mission_id, transport_profile_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(transport_profile_id) do
    ProfileStore.fetch_transport_profile(organization_id, mission_id, transport_profile_id)
  end

  @spec fetch_transport_profile_version(binary(), binary(), pos_integer()) ::
          {:ok, TransportProfile.t()} | {:error, term()}
  def fetch_transport_profile_version(mission_id, transport_profile_id, version)
      when is_binary(mission_id) and is_binary(transport_profile_id) and is_integer(version) and
             version > 0 do
    ProfileStore.fetch_transport_profile_version(mission_id, transport_profile_id, version)
  end

  @spec fetch_transport_profile_version(binary(), binary(), binary(), pos_integer()) ::
          {:ok, TransportProfile.t()} | {:error, term()}
  def fetch_transport_profile_version(organization_id, mission_id, transport_profile_id, version)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(transport_profile_id) and is_integer(version) and version > 0 do
    ProfileStore.fetch_transport_profile_version(
      organization_id,
      mission_id,
      transport_profile_id,
      version
    )
  end

  @spec persist_path_template(binary(), PathTemplate.t()) ::
          {:ok, PathTemplate.t()} | {:error, term()}
  def persist_path_template(organization_id, %PathTemplate{} = path_template)
      when is_binary(organization_id) do
    PathTemplateStore.persist(organization_id, path_template)
  end

  @spec persist_path_template(PathTemplate.t()) :: {:ok, PathTemplate.t()} | {:error, term()}
  def persist_path_template(%PathTemplate{} = path_template) do
    PathTemplateStore.persist(path_template)
  end

  @spec fetch_path_template_version(binary(), binary(), pos_integer()) ::
          {:ok, PathTemplate.t()} | {:error, term()}
  def fetch_path_template_version(mission_id, path_template_id, version)
      when is_binary(mission_id) and is_binary(path_template_id) and is_integer(version) and
             version > 0 do
    PathTemplateStore.fetch_version(mission_id, path_template_id, version)
  end

  @spec fetch_path_template_version(binary(), binary(), binary(), pos_integer()) ::
          {:ok, PathTemplate.t()} | {:error, term()}
  def fetch_path_template_version(organization_id, mission_id, path_template_id, version)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(path_template_id) and is_integer(version) and version > 0 do
    PathTemplateStore.fetch_version(organization_id, mission_id, path_template_id, version)
  end

  @spec version_path_template(binary(), binary(), binary(), map()) ::
          {:ok, PathTemplate.t()} | {:error, term()}
  def version_path_template(organization_id, mission_id, path_template_id, attrs)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(path_template_id) and is_map(attrs) do
    PathTemplateStore.version(organization_id, mission_id, path_template_id, attrs)
  end

  @doc "Active mission link assignments keyed by id, in one read."
  @spec fetch_link_assignments(binary(), binary(), [binary()]) :: %{
          binary() => LinkAssignment.t()
        }
  def fetch_link_assignments(organization_id, mission_id, ids),
    do: LinkAssignmentStore.fetch_many(organization_id, mission_id, ids)

  @doc "Recorded link-assignment pins, including assignments a transport revision superseded."
  @spec fetch_pinned_link_assignments(binary() | nil, binary(), [binary()]) :: %{
          binary() => LinkAssignment.t()
        }
  def fetch_pinned_link_assignments(organization_id, mission_id, ids),
    do: LinkAssignmentStore.fetch_pinned_many(organization_id, mission_id, ids)

  @doc "Exact path template versions keyed by `{id, version}`."
  @spec fetch_path_template_versions(binary(), binary(), [{binary(), pos_integer()}]) :: map()
  def fetch_path_template_versions(organization_id, mission_id, keys),
    do: PathTemplateStore.fetch_versions(organization_id, mission_id, keys)

  @doc "The path template a versioned reference pins."
  @spec fetch_path_template_ref(binary() | nil, binary(), map()) ::
          {:ok, PathTemplate.t()} | {:error, term()}
  def fetch_path_template_ref(organization_id, mission_id, ref),
    do: PathTemplateStore.fetch_ref(organization_id, mission_id, ref)

  @doc "Loads the templates behind `refs` in one read; look each up with `fetch_loaded_path_template_ref/2`."
  @spec load_path_template_refs(binary() | nil, binary(), [map()]) :: map()
  def load_path_template_refs(organization_id, mission_id, refs),
    do: PathTemplateStore.load_refs(organization_id, mission_id, refs)

  @doc "One template out of a `load_path_template_refs/3` result."
  @spec fetch_loaded_path_template_ref(map(), map()) ::
          {:ok, PathTemplate.t()} | {:error, term()}
  def fetch_loaded_path_template_ref(templates, ref),
    do: PathTemplateStore.fetch_loaded_ref(templates, ref)

  @doc "The path a template defines, with the profiles it pins resolved."
  @spec resolve_path_template(PathTemplate.t()) :: {:ok, Path.t()} | {:error, term()}
  def resolve_path_template(%PathTemplate{} = path_template),
    do: PathTemplateStore.resolve(path_template)

  @doc "`resolve_path_template/1` for many templates in one batch."
  @spec resolve_path_templates([PathTemplate.t()]) :: term()
  def resolve_path_templates(templates), do: PathTemplateStore.resolve_many(templates)

  @doc "The versioned references a list of ids stands for (`id_key` names the id field)."
  @spec path_template_refs([binary()], [map()], binary()) :: [map()]
  def path_template_refs(ids, refs, id_key), do: VersionedReferences.refs(ids, refs, id_key)

  @doc "Mission provider profiles keyed by id, in one read."
  @spec fetch_provider_profiles(binary(), binary(), [binary()]) :: %{
          binary() => ProviderProfile.t()
        }
  def fetch_provider_profiles(organization_id, mission_id, ids),
    do: ProfileStore.fetch_provider_profiles(organization_id, mission_id, ids)
end
