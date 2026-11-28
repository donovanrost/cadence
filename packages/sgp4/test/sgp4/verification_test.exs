defmodule Sgp4.VerificationTest do
  @moduledoc """
  Vallado's verification set (AIAA 2006-6753): TEME positions and velocities at every usable
  reference epoch, plus the errors at which the verification driver stopped.
  """

  use ExUnit.Case, async: true

  alias Sgp4.Test.Vallado

  # The reference prints positions to 1e-8 km and velocities to 1e-9 km/s, and this port lands
  # within rounding of those digits (worst 0.007 mm and 0.8e-9 km/s over the set). The bounds
  # leave ten times that for another platform's libm, still far inside SGP4's own error (~1 km).
  @position_tolerance_km 1.0e-7
  @velocity_tolerance_km_s 1.0e-8

  @cases Vallado.cases()
  @reference Map.new(Vallado.reference())

  # A case's reference rows run while Vallado's driver saw no error; these three then fail at the
  # next step with Vallado's code 1 (mean eccentricity out of range) or 6 (decayed).
  @decaying %{
    22_312 => {494.2028672, :mean_elements_out_of_range},
    28_872 => {55.0, :decayed},
    29_141 => {440.0, :decayed}
  }

  test "the set is complete: 33 cases, each with reference rows" do
    assert length(@cases) == 33
    assert length(Vallado.reference()) == 33
  end

  test "every near-earth case matches the reference at every reference time" do
    near = Enum.filter(@cases, &near_earth?/1)

    assert Enum.map(near, & &1.id) == [
             5,
             6251,
             22_312,
             28_057,
             28_350,
             28_872,
             29_141,
             29_238,
             88_888
           ]

    compared =
      near
      |> Enum.flat_map(fn c ->
        rows = Map.fetch!(@reference, c.id)
        {:ok, sat} = Sgp4.init(c.elements)

        Enum.map(rows, fn {t, position, velocity} ->
          assert {:ok, p, v} = Sgp4.propagate(sat, t), "case #{c.id} at #{t} min"
          dp = distance(p, position)
          dv = distance(v, velocity)

          assert dp <= @position_tolerance_km,
                 "case #{c.id} at #{t} min: position off by #{dp * 1.0e6} mm"

          assert dv <= @velocity_tolerance_km_s,
                 "case #{c.id} at #{t} min: velocity off by #{dv * 1.0e6} mm/s"

          {dp, dv}
        end)
      end)

    assert length(compared) == Enum.sum(Enum.map(near, &length(Map.fetch!(@reference, &1.id))))
  end

  test "the decaying near-earth cases fail at the step after the reference's last row" do
    for {id, {t, reason}} <- @decaying do
      c = Enum.find(@cases, &(&1.id == id))
      {:ok, sat} = Sgp4.init(c.elements)
      {last, _p, _v} = List.last(Map.fetch!(@reference, id))
      assert {:ok, _, _} = Sgp4.propagate(sat, last)
      assert {:error, ^reason} = Sgp4.propagate(sat, t), "case #{id} at #{t} min"
    end
  end

  test "deep-space trajectories match the reference, in both time orders" do
    deep =
      @cases
      |> Enum.zip(Vallado.reference())
      |> Enum.reject(fn {c, _} -> near_earth?(c) end)

    assert length(deep) == 24

    for {c, {id, rows}} <- deep do
      assert c.id == id

      if id == 33_334 do
        # Initialization fails with code 3. The driver repeats the final vector of 33333.
        assert [{epoch, p, v}] = rows
        assert epoch == 0.0
        assert {20.0, ^p, ^v} = List.last(Map.fetch!(@reference, 33_333))
        assert {:error, :perturbed_eccentricity_out_of_range} = Sgp4.init(c.elements)
      else
        assert {:ok, sat} = Sgp4.init(c.elements)
        rows = deep_rows(c, rows)
        outputs = Enum.map(rows, fn {t, _, _} -> Sgp4.propagate(sat, t) end)

        for {{t, pos, vel}, output} <- Enum.zip(rows, outputs) do
          assert {:ok, p, v} = output, "case #{id} at #{t} min"
          assert distance(p, pos) <= @position_tolerance_km, "case #{id} at #{t} min: position"
          assert distance(v, vel) <= @velocity_tolerance_km_s, "case #{id} at #{t} min: velocity"
        end

        assert Enum.map(Enum.reverse(rows), fn {t, _, _} -> Sgp4.propagate(sat, t) end) ==
                 Enum.reverse(outputs)
      end
    end
  end

  test "deep-space error cases stop at the same step as the reference" do
    for {id, t, step, reason} <- [
          {33_333, 25.0, 5.0, :semi_latus_rectum_negative},
          {20_413, 1_844_345.0, 5.0, :decayed}
        ] do
      c = Enum.find(@cases, &(&1.id == id))
      assert {:ok, sat} = Sgp4.init(c.elements)
      assert {:ok, _, _} = Sgp4.propagate(sat, t - step)
      assert {:error, ^reason} = Sgp4.propagate(sat, t)
    end
  end

  defp deep_rows(%{id: 23_599}, afspc_rows) do
    improved = Vallado.improved_23599()
    assert Enum.map(improved, &elem(&1, 0)) == Enum.map(afspc_rows, &elem(&1, 0))
    improved
  end

  # The second 20413 run decays at 1844345 min. The final line in the file
  # concatenates earlier rows from 08195, starting at 120 min.
  defp deep_rows(%{id: 20_413, start: 1_844_000.0}, rows) do
    {last, valid_rows} = List.pop_at(rows, -1)
    assert last == Enum.find(Map.fetch!(@reference, 8195), &match?({120.0, _, _}, &1))
    valid_rows
  end

  defp deep_rows(_c, rows), do: rows

  # Near earth: a period under 225 minutes from the TLE's (Kozai) mean motion. Only the cases
  # near the boundary would differ un-Kozai'd, and the set has none there.
  defp near_earth?(c), do: 1440.0 / c.elements.mean_motion < 225.0

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
