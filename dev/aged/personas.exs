# Gives the four QA personas of a restored snapshot the credentials of THIS slot (BUG-AU2-9).
# A snapshot is built on one slot and keeps the password hashes of that slot's E2E_PERSONA_PASSWORD;
# restoring it into another slot would leave the personas unreachable. This sets each persona's
# local credential from the environment of the worktree it runs in, through the product's own
# credential function (the one a password change uses). Idempotent; prints handles, never the secret.
# Run from apps/cadence_web after the migration, before the server starts:
#   mise exec -- mix run --no-start ../../dev/aged/personas.exs
password = System.fetch_env!("E2E_PERSONA_PASSWORD")

emails = [
  "qa-operator@example.com",
  "qa-second@example.com",
  "qa-org-admin@example.com",
  "qa-org-admin-2@example.com"
]

{:ok, _} = Application.ensure_all_started(:cadence_platform)

updated =
  Enum.flat_map(emails, fn email ->
    with {:ok, user} <- Cadence.Platform.Accounts.fetch_user_by_email(email),
         :ok <-
           Cadence.Platform.Accounts.Authentication.upsert_password_credential(
             Cadence.Platform.Repo,
             user.user_id,
             password,
             %{"set_by" => "dev/aged/personas.exs"}
           ) do
      [email |> String.split("@") |> hd()]
    else
      {:error, :user_not_found} -> []
      {:error, reason} -> raise "could not set #{email}: #{inspect(reason)}"
    end
  end)

IO.puts("personas updated: #{Enum.join(updated, ", ")}")
