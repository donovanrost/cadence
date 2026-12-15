defmodule Cadence.Platform.Attention.Merge do
  @moduledoc """
  The generic merge of every source's issues: drop what another issue supersedes, then sort by
  priority, acknowledged last, `due_at`, `since` and `lead?`, with the id as the final tie-break so
  the order is total. Pure; knows no source and no area.
  """

  alias Cadence.Platform.Attention.Contracts.Issue

  @doc "Superseded issues dropped, the rest in operator order."
  @spec merge([Issue.t()]) :: [Issue.t()]
  def merge(issues) do
    hidden = issues |> Enum.flat_map(& &1.supersedes) |> MapSet.new()

    issues
    |> Enum.reject(&MapSet.member?(hidden, &1.cause_key))
    |> Enum.sort_by(&sort_key/1)
  end

  @doc """
  `p1`, `p2`, `p3` and `spacecraft_p1` (distinct craft over the P1 issues). With `known` (the ids the
  consumer could name), only those craft count.
  """
  @spec counts([Issue.t()], MapSet.t() | nil) :: %{
          p1: non_neg_integer(),
          p2: non_neg_integer(),
          p3: non_neg_integer(),
          spacecraft_p1: non_neg_integer()
        }
  def counts(issues, known \\ nil) do
    frequencies = Enum.frequencies_by(issues, & &1.priority)

    %{
      p1: Map.get(frequencies, 1, 0),
      p2: Map.get(frequencies, 2, 0),
      p3: Map.get(frequencies, 3, 0),
      spacecraft_p1:
        issues
        |> Enum.filter(&(&1.priority == 1))
        |> Enum.flat_map(& &1.spacecraft_ids)
        |> Enum.uniq()
        |> Enum.filter(&(is_nil(known) or MapSet.member?(known, &1)))
        |> length()
    }
  end

  defp sort_key(%Issue{} = issue) do
    {issue.priority, if(issue.acknowledged?, do: 1, else: 0), unix(issue.due_at),
     unix(issue.since), if(issue.lead?, do: 0, else: 1), issue.id}
  end

  # nil sorts after every time.
  defp unix(nil), do: :infinity
  defp unix(%DateTime{} = at), do: DateTime.to_unix(at, :microsecond)
end
