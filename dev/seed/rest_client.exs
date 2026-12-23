defmodule EarendilRestClient do
  @moduledoc "HTTP session client shared by the standalone Earendil seed and live rehearsal."

  @api_base "/api/v1"

  @doc """
  Signs in through the console's sign-in API. With `admin?: true` (the default, for the
  environment admin) it then enters admin mode through the product's own step-up
  (`enter_admin_mode/2`): sign-in never turns admin mode on (#1290).
  """
  def sign_in(base, email, password, opts \\ []) do
    client = guest(base)
    {client, _} = request!(client, :post, "/auth/sign-in", %{email: email, password: password})
    {client, session} = request!(%{client | csrf: nil}, :get, "/session")
    client = %{client | csrf: session["csrf_token"]}

    if Keyword.get(opts, :admin?, true),
      do: enter_admin_mode(client, password),
      else: {client, session}
  end

  @doc """
  The audited admin-mode step-up (`POST /session/admin-mode`) with the signed-in admin's own
  password; it lasts the server's TTL (1 h). Answers the client and the refetched session, whose
  capabilities and organizations change with admin mode.
  """
  def enter_admin_mode(client, password) do
    {client, _} = request!(client, :post, "/session/admin-mode", %{password: password})
    {client, session} = request!(client, :get, "/session")

    unless session["admin_mode"] == true,
      do: raise("admin sign-in: the admin-mode step-up did not turn admin mode on")

    {%{client | csrf: session["csrf_token"]}, session}
  end

  def guest(base) do
    client = %{base: String.trim_trailing(base, "/"), cookies: %{}, csrf: nil}
    {client, page} = request!(client, :get, "/console/sign-in", nil, api?: false)
    [_, csrf] = Regex.run(~r/<meta name="csrf-token" content="([^"]+)"/, page)
    %{client | csrf: csrf}
  end

  def select_organization(client, organization_id) do
    {client, session} =
      request!(client, :put, "/session/organization", %{organization_id: organization_id})

    {%{client | csrf: session["csrf_token"]}, session}
  end

  @doc "Like `request!/5`, but answers the whole body (`data` and `meta`), for cursor-paged reads."
  def request_envelope!(client, method, path),
    do: request!(client, method, path, nil, envelope?: true)

  def request!(client, method, path, body \\ nil, opts \\ []) do
    url = client.base <> if(Keyword.get(opts, :api?, true), do: @api_base, else: "") <> path
    accept = if Keyword.get(opts, :api?, true), do: "application/json", else: "text/html"

    options = [
      method: method,
      url: url,
      headers: headers(client, accept),
      receive_timeout: 120_000,
      retry: false
    ]

    options = if body, do: Keyword.put(options, :json, body), else: options

    options =
      if opts[:multipart],
        do: Keyword.put(options, :form_multipart, opts[:multipart]),
        else: options

    case Req.request(options) do
      {:ok, response} ->
        response!(client, method, path, response, Keyword.get(opts, :envelope?, false))

      {:error, error} ->
        raise("#{method} #{path}: #{Exception.message(error)}")
    end
  end

  defp headers(client, accept) do
    headers = [{"accept", accept}]
    headers = if client.csrf, do: [{"x-csrf-token", client.csrf} | headers], else: headers

    if map_size(client.cookies) == 0 do
      headers
    else
      cookie = Enum.map_join(client.cookies, "; ", fn {name, value} -> "#{name}=#{value}" end)
      [{"cookie", cookie} | headers]
    end
  end

  defp response!(client, method, path, response, envelope?) do
    unless response.status in 200..299,
      do: raise("#{method} #{path} (HTTP #{response.status}): #{inspect(response.body)}")

    cookies =
      Enum.reduce(Req.Response.get_header(response, "set-cookie"), client.cookies, &cookie/2)

    data =
      if is_map(response.body) and not envelope?,
        do: Map.get(response.body, "data", response.body),
        else: response.body

    {%{client | cookies: cookies}, data}
  end

  defp cookie(line, cookies) do
    [pair | _] = String.split(line, ";", parts: 2)

    case String.split(pair, "=", parts: 2) do
      [name, value] -> Map.put(cookies, name, value)
      _ -> cookies
    end
  end
end
