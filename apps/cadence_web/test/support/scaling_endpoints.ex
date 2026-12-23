defmodule CadenceWeb.ScalingEndpoints do
  @moduledoc """
  The console API's GET routes, read from the router, and what a scaling world can fill in for
  them (AU1's sweep). A route is `covered` when every path parameter is one the world owns
  (mission, organization, the first spacecraft and its managed source endpoint); the others need
  a row the recipe does not make (a command group, a dashboard, a pass) and are listed as such
  so the coverage table is complete by construction.
  """

  @prefix "/api/v1"

  @doc "Every GET route under `/api/v1`: `%{path, params}`, `path` as the router has it."
  @spec routes() :: [%{path: String.t(), params: [String.t()]}]
  def routes do
    CadenceWeb.Router.__routes__()
    |> Enum.filter(&(&1.verb == :get and String.starts_with?(&1.path, @prefix)))
    |> Enum.map(fn route ->
      params = Regex.scan(~r/:([a-z_]+)/, route.path, capture: :all_but_first) |> List.flatten()
      %{path: String.replace_prefix(route.path, @prefix, ""), params: params}
    end)
    |> Enum.uniq()
    |> Enum.sort_by(& &1.path)
  end

  @known ~w(mission_id organization_id spacecraft_id source_endpoint_id)

  @doc "Routes whose every parameter the world can fill."
  @spec covered() :: [map()]
  def covered, do: Enum.filter(routes(), &Enum.all?(&1.params, fn p -> p in @known end))

  @doc "Routes that need a row the worlds do not make."
  @spec needs_rows() :: [map()]
  def needs_rows, do: routes() -- covered()

  @doc "The label of a route: the key a known finding uses (`\"GET /counts\"`, mission prefix dropped)."
  @spec label(map()) :: String.t()
  def label(%{path: path}),
    do: "GET " <> String.replace(path, ~r{^/missions/:mission_id}, "")

  # Routes that answer 422 without a query string, with the string that makes them answer.
  @queries %{
    "/predicted-passes" => "from=2026-12-17T00:00:00Z&to=2026-12-18T00:00:00Z",
    "/spacecraft/:spacecraft_id/predicted-passes" =>
      "from=2026-12-17T00:00:00Z&to=2026-12-18T00:00:00Z",
    "/contact-plans/days" => "from=2026-12-17&to=2026-12-24",
    "/contact-plans/demand" => "day=2026-12-17",
    "/contact-plans/current" => "day=2026-12-17",
    # The craft whose awaiting request is read (`:spacecraft_id` is filled like a path segment).
    "/command-groups/awaiting-go" => "target=:spacecraft_id",
    # A fixed window: the cursor of page 1 is bound to it (the default is "from now").
    "/contact-findings" => "from=2026-12-17T00:00:00Z&to=2026-12-17T06:00:00Z"
  }

  @doc """
  Routes that do not answer 200 in a world, and why. The sweep asserts they still do not (strict:
  an entry whose route starts answering 200 must be removed), so coverage can only grow.
  """
  @spec not_exercised() :: %{String.t() => String.t()}
  def not_exercised do
    %{
      "/admin/audit" => "needs a platform administrator, not a mission member",
      "/admin/organizations" => "needs a platform administrator, not a mission member",
      "/admin/organizations/slug" => "needs a platform administrator, not a mission member",
      "/admin/runtime" => "needs a platform administrator, not a mission member",
      "/admin/service-identities" => "needs a platform administrator, not a mission member",
      "/attention/contact_settlement" => "needs a reservation id (a booked pass)",
      "/config/compare" => "needs two revisions of the mission's configuration",
      "/config/rollback" => "needs a past revision to roll back to",
      "/single-bookings/routes" => "needs a spacecraft with a booking route",
      "/spacecraft/:spacecraft_id/configuration/workspace" =>
        "needs an active configuration of the spacecraft (422 without)",
      "/source-endpoints/:source_endpoint_id" =>
        "the world's managed endpoint is not a console source endpoint"
    }
  end

  @doc "The query string a route needs: empty, or `?a=b`."
  @spec query(map()) :: String.t()
  def query(%{path: path}) do
    case Map.get(@queries, String.replace_prefix(path, "/missions/:mission_id", "")) do
      nil -> ""
      q -> "?" <> q
    end
  end

  @doc "The lists that take `?limit=` and a `cursor` (their page costs are checked as `:page`)."
  @spec paged() :: [String.t()]
  def paged,
    do:
      ~w(/fleet /spacecraft /spacecraft/names /events /command-groups /predicted-passes /alarms /contact-findings /dashboards/scope-spacecraft)

  @doc "The request path for `route` in `world`."
  @spec path(map(), map()) :: String.t()
  def path(world, %{path: path}) do
    craft = hd(world.spacecraft).spacecraft_id

    path
    |> String.replace(":mission_id", world.mission.mission_id)
    |> String.replace(":organization_id", world.org.organization_id)
    |> String.replace(":spacecraft_id", craft)
    |> String.replace(":source_endpoint_id", hd(world.endpoints))
    |> then(&(@prefix <> &1))
  end

  @doc "The request path for `route` in `world`, with its query string."
  @spec request_path(map(), map()) :: String.t()
  def request_path(world, route),
    do:
      path(world, route) <>
        String.replace(query(route), ":spacecraft_id", hd(world.spacecraft).spacecraft_id)
end
