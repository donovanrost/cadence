defmodule CadenceWeb.Console.Platform.AccountController do
  @moduledoc """
  The signed-in user's own password and sessions under `/api/v1/account`.
  Contract: docs/apogee/api/session.md.
  """

  use CadenceWeb, :controller

  alias Cadence.Platform.Accounts
  alias CadenceWeb.Console.Fleet.ConfigJSON
  alias CadenceWeb.Console.Problem
  alias CadenceWeb.ConsoleSocket

  def change_password(conn, params) do
    case Accounts.change_password(user(conn), token(conn), params, ip: conn.remote_ip) do
      {:ok, signed_out} ->
        ConsoleSocket.disconnect_sessions(signed_out)
        send_resp(conn, :no_content, "")

      {:error, {:too_many_attempts, retry_after}} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(retry_after))
        |> Problem.respond(:too_many_attempts, %{retry_after: retry_after})

      {:error, {:invalid, details}} ->
        Problem.respond(conn, :invalid_params, details)

      {:error, :invalid_credentials} ->
        Problem.respond(conn, :current_password_incorrect)

      {:error, :password_managed_externally} ->
        Problem.respond(conn, :password_managed_externally)

      {:error, _reason} ->
        Problem.respond(conn, :invalid_params)
    end
  end

  def sessions(conn, _params) do
    sessions = Accounts.list_sessions(user(conn).user_id, token(conn))
    json(conn, %{data: ConfigJSON.encode(%{sessions: sessions})})
  end

  def revoke_others(conn, _params) do
    signed_out = Accounts.revoke_other_sessions(user(conn).user_id, token(conn))
    ConsoleSocket.disconnect_sessions(signed_out)
    json(conn, %{data: %{revoked: length(signed_out)}})
  end

  def revoke_session(conn, %{"session_id" => session_id}) do
    case Accounts.revoke_session(user(conn).user_id, session_id, token(conn)) do
      # Revoking the session you're using signs you out here too.
      {:ok, %{current: true, token_digest: digest}} ->
        ConsoleSocket.disconnect_sessions([digest])
        conn |> configure_session(drop: true) |> send_resp(:no_content, "")

      {:ok, %{current: false, token_digest: digest}} ->
        ConsoleSocket.disconnect_sessions([digest])
        send_resp(conn, :no_content, "")

      {:error, :session_not_found} ->
        Problem.respond(conn, :session_not_found)
    end
  end

  defp user(conn), do: conn.assigns.current_scope.user
  defp token(conn), do: conn.assigns.console_credentials.session_token
end
