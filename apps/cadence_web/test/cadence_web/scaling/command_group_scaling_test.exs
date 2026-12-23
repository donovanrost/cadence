defmodule CadenceWeb.Scaling.CommandGroupScalingTest do
  @moduledoc """
  The command group flow, request by request: preflight, create, and the GO decision. Scales with
  the fleet (4 vs 40 spacecraft, the 3 targeted ones fixed) and with the group's members (3 vs 15
  targets in a fleet of 15). The domain-level `FlatQueriesTest` in `cadence_commanding` is the
  twin of the member case. Replaces the #1051 ceiling test (P1 section 7); the fixed cost of each
  request is the time target's business (the writes are operator-critical, 300 ms).

  Each measured create and decision makes its own group first (unmeasured).
  """
  use CadenceWeb.ScalingCase, async: false

  alias CadenceWeb.ScalingWorlds

  setup_all do
    %{
      fleet: Scaling.worlds(&ScalingWorlds.command_group(&1, 3)),
      members: Scaling.worlds(&ScalingWorlds.command_group(15, &1), sizes: {3, 15})
    }
  end

  defp preflight(w), do: post(w.requester, w.base <> "/command-groups/preflight", w.body)

  # The measured create, then the group is aborted so the next run does not meet it as a conflict.
  defp create(w) do
    digest = w |> preflight() |> json_response(200) |> get_in(["data", "digest"])
    conn = submit(w, digest, [])
    abort(w, conn)
    conn
  end

  # An earlier measured group still queued on the same targets is a `conflicts` HOLD; the
  # operator acknowledges it (with a note) and submits again, and that submit is the one measured.
  defp submit(w, digest, acks) do
    body = Map.merge(w.body, %{"preflight_digest" => digest, "acknowledged_holds" => acks})

    case post(w.requester, w.base <> "/command-groups", body) do
      %{status: 422} = conn when acks == [] ->
        holds = json_response(conn, 422)["error"]["details"]["holds"]

        submit(
          w,
          digest,
          for(h <- holds, do: Map.take(h, ["key", "hold_basis"]) |> Map.put("note", "scaling"))
        )

      conn ->
        conn
    end
  end

  defp decide(w) do
    id =
      w
      |> submit(w |> preflight() |> json_response(200) |> get_in(["data", "digest"]), [])
      |> json_response(201)
      |> get_in(["data", "id"])

    shown = w.approver |> get(w.base <> "/command-groups/#{id}") |> json_response(200)
    decision = %{"kind" => "go", "expected_review" => shown["data"]["review_token"]}
    conn = post(w.approver, w.base <> "/command-groups/#{id}/decision", decision)
    assert %{"data" => %{"state" => "queued"}} = json_response(conn, 200)
    post(w.requester, w.base <> "/command-groups/#{id}/abort", %{"reason" => "scaling"})
    conn
  end

  defp abort(w, created) do
    id = json_response(created, 201)["data"]["id"]
    post(w.requester, w.base <> "/command-groups/#{id}/abort", %{"reason" => "scaling"})
  end

  # A group's members are written (create, decision) and checked (preflight) one row each by
  # design, so for the members quantity the rows are `:output`; the statements must still be equal.
  for {quantity, key, class} <- [
        {:spacecraft, :fleet, :constant},
        {:members, :members, :output}
      ],
      {endpoint, run} <- [
        {"POST /command-groups/preflight", :preflight},
        {"POST /command-groups", :create},
        {"POST /command-groups/:id/decision", :decide}
      ] do
    test "#{endpoint} scales with #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(key)],
        [endpoint: unquote(endpoint), quantity: unquote(quantity), class: unquote(class)],
        &apply_run(unquote(run), &1)
      )
    end
  end

  defp apply_run(:preflight, w), do: preflight(w)
  defp apply_run(:create, w), do: create(w)
  defp apply_run(:decide, w), do: decide(w)
end
