defmodule Cadence.ContactPlanning.ContactRequirements.DayDemand do
  @moduledoc """
  The contact demand of UTC days in one statement (R76, QA-4101): per day, how many craft have a
  rule, how many contacts are needed and when the first window starts. The requirements whose
  window overlaps a day, the templates' targets (`TemplateTargets.Reads`, over the fleet
  directory) and the occurrences already materialized are joined in SQL, so the rows read are one
  per day, whatever the number of requirements or craft. Elixir ships only what is pure: each
  active template's occurrences in each day (schedule maths over no data).

  A requirement counts on every day its window overlaps. An occurrence already materialized for a
  craft (`generation` metadata: template, occurrence second, craft) counts once, as its
  requirement. The schedule range includes its `until`; that occurrence belongs to the next day.
  """

  alias Cadence.ContactPlanning.ContactRequirements
  alias Cadence.ContactPlanning.ContactRequirements.TemplateTargets.Reads

  @statement """
  , days AS (
    SELECT * FROM unnest($4::int[], $5::timestamp[], $6::timestamp[]) AS d(idx, from_at, until_at)),
  req AS (
    SELECT d.idx, v.spacecraft_id, v.contact_count AS n, v.earliest_start,
           coalesce(v.metadata->'value', v.metadata)#>>'{generation,contact_requirement_template_id}' AS gen_key,
           floor(extract(epoch FROM
             (coalesce(v.metadata->'value', v.metadata)#>>'{generation,occurrence_at}')::timestamptz))::bigint AS gen_at
      FROM contact_planning.contact_requirements r
      JOIN contact_planning.contact_requirement_versions v
        ON v.organization_id = r.organization_id AND v.mission_id = r.mission_id
       AND v.contact_requirement_id = r.contact_requirement_id AND v.version = r.current_version
      JOIN days d ON v.earliest_start < d.until_at AND v.latest_end > d.from_at
     WHERE r.organization_id = $2 AND r.mission_id = $3 AND r.lifecycle_state = 'active'),
  need AS (
    SELECT o.idx, m.spacecraft_id, o.n, o.at
      FROM unnest($7::int[], $8::text[], $9::bigint[], $10::int[]) AS o(idx, key, at, n)
      JOIN members m ON m.key = o.key
     WHERE NOT EXISTS (
       SELECT 1 FROM req q
        WHERE q.idx = o.idx AND q.gen_key = o.key AND q.gen_at = o.at
          AND q.spacecraft_id = m.spacecraft_id))
  SELECT d.idx,
         (SELECT count(DISTINCT s.id) FROM (
            SELECT spacecraft_id AS id FROM req WHERE idx = d.idx
            UNION ALL SELECT spacecraft_id FROM need WHERE idx = d.idx) s),
         (SELECT coalesce(sum(n), 0) FROM req WHERE idx = d.idx)
           + (SELECT coalesce(sum(n), 0) FROM need WHERE idx = d.idx),
         (SELECT min(earliest_start) FROM req WHERE idx = d.idx AND earliest_start >= d.from_at),
         (SELECT min(at) FROM need WHERE idx = d.idx),
         (SELECT count(*) FROM craft)
    FROM days d
  """

  @doc "`%{day => demand}` for the given UTC days (not empty)."
  @spec days(binary(), binary(), [Date.t(), ...]) :: %{Date.t() => map()}
  def days(organization_id, mission_id, days) do
    templates =
      ContactRequirements.list_requirement_templates(organization_id, mission_id,
        lifecycle_state: :active
      )

    targets =
      Enum.map(templates, fn {template, version} ->
        {template.contact_requirement_template_id, version.target_document}
      end)

    bounds = Enum.map(days, &bounds/1)
    occurrences = occurrences(templates, bounds)

    {idx, from, until} =
      unzip3(Enum.with_index(bounds, fn {f, u}, i -> {i, naive(f), naive(u)} end))

    {o_idx, o_key, o_at, o_n} = unzip4(occurrences)

    rows =
      Reads.members_cte()
      |> Kernel.<>(@statement)
      |> Reads.query([
        Reads.encode(targets),
        organization_id,
        mission_id,
        idx,
        from,
        until,
        o_idx,
        o_key,
        o_at,
        o_n
      ])

    by_index = Map.new(rows, fn [i | rest] -> {i, rest} end)

    days
    |> Enum.with_index()
    |> Map.new(fn {day, i} ->
      [with_rules, needed, request_start, occurrence_at, total] = Map.fetch!(by_index, i)

      {day,
       %{
         day: day,
         spacecraft_with_rules: with_rules,
         contacts_needed: needed,
         without_rule: max(total - with_rules, 0),
         spacecraft_total: total,
         first_window_at: first_window(request_start, occurrence_at)
       }}
    end)
  end

  defp bounds(day),
    do:
      {DateTime.new!(day, ~T[00:00:00], "Etc/UTC"),
       DateTime.new!(Date.add(day, 1), ~T[00:00:00], "Etc/UTC")}

  defp occurrences(templates, bounds) do
    for {{from, until}, idx} <- Enum.with_index(bounds),
        {template, version} <- templates,
        count = (version.requirement_document || %{})["contact_count"] || 1,
        occurrence <- ContactRequirements.preview_template_occurrences(version, from, until),
        DateTime.before?(occurrence, until) do
      {idx, template.contact_requirement_template_id, DateTime.to_unix(occurrence), count}
    end
  end

  # U61: the first window that STARTS in the day. A requirement carried over from the day before
  # (its window opened then) doesn't start this day's countdown.
  defp first_window(request_start, occurrence_at) do
    [
      request_start && DateTime.from_naive!(request_start, "Etc/UTC"),
      occurrence_at && DateTime.from_unix!(occurrence_at)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.min(DateTime, fn -> nil end)
  end

  defp naive(datetime), do: DateTime.to_naive(datetime)

  defp unzip3(list),
    do: {Enum.map(list, &elem(&1, 0)), Enum.map(list, &elem(&1, 1)), Enum.map(list, &elem(&1, 2))}

  defp unzip4(list),
    do: {
      Enum.map(list, &elem(&1, 0)),
      Enum.map(list, &elem(&1, 1)),
      Enum.map(list, &elem(&1, 2)),
      Enum.map(list, &elem(&1, 3))
    }
end
