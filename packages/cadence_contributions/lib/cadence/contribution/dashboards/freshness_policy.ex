defmodule Cadence.Contribution.Dashboards.FreshnessPolicy do
  @moduledoc """
  Reads and merges source freshness policies (`stale_after_ms`).

  The dashboard engine interprets watermarks against the policy (`Cadence.Workspace.Dashboards.SourceFreshness`);
  parsing and merging the policy needs no watermark, so the observable kinds share it from here.
  """

  @spec resolve([map() | nil]) :: map()
  def resolve(policies) when is_list(policies) do
    policies
    |> Enum.map(&normalize/1)
    |> Enum.reject(&(&1 == %{}))
    |> Enum.reduce(%{}, &merge_policy/2)
  end

  @spec normalize(term()) :: map()
  def normalize(nil), do: %{}

  def normalize(policy) when is_map(policy) do
    policy
    |> Enum.reduce(%{}, fn {key, value}, acc ->
      case normalize_policy_key(key) do
        nil -> acc
        normalized_key -> Map.put(acc, normalized_key, value)
      end
    end)
    |> normalize_stale_after()
  end

  def normalize(_policy), do: %{}

  defp normalize_policy_key(key) when key in [:stale_after_ms, :stale_after], do: :stale_after_ms
  defp normalize_policy_key("stale_after_ms"), do: :stale_after_ms
  defp normalize_policy_key("stale_after"), do: :stale_after_ms
  defp normalize_policy_key(_key), do: nil

  defp normalize_stale_after(%{stale_after_ms: value} = policy) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> %{policy | stale_after_ms: integer}
      _error -> Map.delete(policy, :stale_after_ms)
    end
  end

  defp normalize_stale_after(%{stale_after_ms: value} = policy) when is_integer(value),
    do: policy

  defp normalize_stale_after(%{stale_after_ms: _value} = policy),
    do: Map.delete(policy, :stale_after_ms)

  defp normalize_stale_after(policy), do: policy

  defp merge_policy(policy, acc) do
    Map.merge(acc, policy, fn
      :stale_after_ms, left, right when is_integer(left) and is_integer(right) -> min(left, right)
      _key, _left, right -> right
    end)
  end
end
