defmodule Cadence.Contacts.Settlement.PassResultsCloseOutTest do
  @moduledoc """
  R121 (QA-MS304): the close-out sweep finds the passes still to close out by an anti-join, so it
  finishes on a mission whose history holds tens of thousands of closed results. It was a
  `NOT IN (subquery)` that Postgres cannot hash once the subquery outgrows `work_mem`: every
  candidate row scanned the whole list and the statement was cancelled at the timeout.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Contacts.Settlement.PassResults
  alias Cadence.Platform.Repo
  alias Cadence.ProviderChangeFixtures

  defmodule SilentClient do
    @moduledoc false
  end

  @after_los ~U[2026-07-20 13:00:00Z]
  @closed 30_000

  setup do
    %{c: ProviderChangeFixtures.setup_contact(%{}, starts_at: ~U[2026-07-20 12:00:00.000000Z])}
  end

  # `n` completed reservations and a closed result for each, copied from the fixture's reservation.
  defp age!(c, n) do
    Repo.query!("SET LOCAL work_mem = '64kB'")

    Repo.query!(
      """
      CREATE TEMP TABLE aged_reservations ON COMMIT DROP AS
      SELECT r.*, g.n AS aged_n FROM contacts.provider_reservations r,
        generate_series(1, $2::int) AS g(n)
      WHERE r.provider_reservation_id = $1
      """,
      [c.reservation.provider_reservation_id, n]
    )

    Repo.query!("""
    UPDATE aged_reservations SET
      provider_reservation_id = provider_reservation_id || '-aged-' || aged_n,
      idempotency_key = idempotency_key || '-aged-' || aged_n,
      scheduled_contact_id = scheduled_contact_id || '-aged-' || aged_n,
      provider_contact_ref = NULL, lifecycle_state = 'completed', pass_closed_at = ends_at
    """)

    Repo.query!("ALTER TABLE aged_reservations DROP COLUMN aged_n")
    Repo.query!("INSERT INTO contacts.provider_reservations SELECT * FROM aged_reservations")

    Repo.query!("""
    INSERT INTO contacts.contact_pass_results
      (provider_reservation_id, organization_id, mission_id, provider_id, spacecraft_id,
       planned_aos, planned_los, planned_seconds, outcome, closed_at, inserted_at, updated_at)
    SELECT provider_reservation_id, organization_id, mission_id, provider_id, spacecraft_id,
           starts_at, ends_at, 600, 'realized', ends_at, inserted_at, updated_at
    FROM contacts.provider_reservations WHERE provider_reservation_id LIKE '%-aged-%'
    """)

    Repo.query!("ANALYZE contacts.provider_reservations")
    Repo.query!("ANALYZE contacts.contact_pass_results")
  end

  # The rows each scan node of the sweep's statement actually read.
  defp scanned_rows(query) do
    [%{"Plan" => plan}] = Repo.explain(:all, query, analyze: true, format: :map)
    scans(plan)
  end

  defp scans(%{"Node Type" => type, "Relation Name" => relation} = node) do
    [{type, relation, node["Actual Rows"] * node["Actual Loops"]} | children(node)]
  end

  defp scans(node), do: children(node)
  defp children(node), do: node |> Map.get("Plans", []) |> Enum.flat_map(&scans/1)

  test "the sweep reads only the reservations still to close, not the closed history", %{c: c} do
    age!(c, 2_000)

    reads =
      c.organization_id
      |> PassResults.sweep_query(@after_los)
      |> scanned_rows()
      |> Enum.filter(fn {_type, relation, _rows} -> relation == "provider_reservations" end)

    assert [_ | _] = reads
    assert Enum.sum(for {_type, _relation, rows} <- reads, do: rows) <= 10, inspect(reads)
  end

  test "the close-out finishes with tens of thousands of closed results", %{c: c} do
    age!(c, @closed)
    Repo.query!("SET LOCAL statement_timeout = '3s'")

    assert %{recorded: 1} =
             PassResults.close_out(c.organization_id, now: @after_los, client: SilentClient)
  end
end
