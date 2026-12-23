defmodule Cadence.Commanding.CommandGroupViews.Expiry do
  @moduledoc """
  ux U75 (DECISIONS #97): how a group's expiry went, for its list row and read ("Expired · 2 of 5
  sent"). A group's members share one `expires_at`, so when it passes every member not yet sent
  ends `expired` at once.

  `%{expires_at, expired, sent, total}` once at least one member ended `expired`, else `nil`:
  `expired` counts members with `end_reason: :expired`; `sent` members that went out (released,
  in flight, or verified either way); `total` the group's `member_count`.
  """

  @doc """
  The summary of `group` from its delivery counts (`MemberStages.progress/3`: `expired` members
  and members `sent`, a stage that means the member went out).
  """
  @spec summary(map(), %{expired: non_neg_integer(), sent: non_neg_integer()}) :: map() | nil
  def summary(_group, %{expired: 0}), do: nil

  def summary(group, %{expired: expired, sent: sent}) do
    %{
      expires_at: expires_at(group),
      expired: expired,
      sent: sent,
      total: group.member_count
    }
  end

  defp expires_at(%{release: %{"expires_at" => %DateTime{} = at}}), do: at

  defp expires_at(%{release: %{"expires_at" => iso}}) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, at, _offset} -> at
      _invalid -> nil
    end
  end

  defp expires_at(_group), do: nil
end
