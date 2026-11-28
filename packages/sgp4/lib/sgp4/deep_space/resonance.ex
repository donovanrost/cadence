defmodule Sgp4.DeepSpace.Resonance do
  @moduledoc false

  # Vallado AIAA 2006-6753: the resonance coefficients from dsinit and the
  # 720-minute Euler-Maclaurin integrator from dspace.
  import Sgp4.Constants, only: [twopi: 0, x2o3: 0, xke: 0]

  @rotation 4.37526908801129966e-3
  @step 720.0
  @step2 259_200.0

  def init(elements, l, {_dedt, _didt, dmdt, domdt, dnodt}) do
    %{ecco: e, mo: mo, nodeo: node, argpo: argp, gmst_epoch: gsto} = elements
    %{mdot: mdot, argpdot: argpdot, nodedot: nodedot} = elements
    no = l.no

    cond do
      no > 0.0034906585 and no < 0.0052359877 ->
        longitude = mod(mo + node + argp - gsto)
        rate = mdot + (argpdot + nodedot) - @rotation + dmdt + domdt + dnodt - no
        {:synchronous, longitude, rate, synchronous(l, e)}

      no >= 0.00826 and no <= 0.00924 and e >= 0.5 ->
        longitude = mod(mo + node + node - gsto - gsto)
        rate = mdot + dmdt + 2.0 * (nodedot + dnodt - @rotation) - no
        {:half_day, longitude, rate, {argp, argpdot, half_day(l, e)}}

      true ->
        nil
    end
  end

  defp synchronous(%{no: n, cosio: ci, sinio: si}, e) do
    e2 = e * e
    a = :math.pow(n / xke(), x2o3())
    g200 = 1.0 + e2 * (-2.5 + 0.8125 * e2)
    g310 = 1.0 + 2.0 * e2
    g300 = 1.0 + e2 * (-6.0 + 6.60937 * e2)
    f220 = 0.75 * (1.0 + ci) * (1.0 + ci)
    f311 = 0.9375 * si * si * (1.0 + 3.0 * ci) - 0.75 * (1.0 + ci)
    f330 = 1.875 * (1.0 + ci) * (1.0 + ci) * (1.0 + ci)
    base = 3.0 * n * n * a * a

    {base * f311 * g310 * 2.1460748e-6 * a, 2.0 * base * f220 * g200 * 1.7891679e-6,
     3.0 * base * f330 * g300 * 2.2123015e-7 * a}
  end

  defp half_day(%{no: n, cosio: ci, sinio: si}, e) do
    {g211, g310, g322, g410, g422, g520} = eccentricity_terms(e)
    {g521, g532, g533} = high_order_terms(e)
    g201 = -0.306 - (e - 0.64) * 0.440
    {f220, f221, f321, f322, f441, f442, f522, f523, f542, f543} = inclination_terms(ci, si)
    a = :math.pow(n / xke(), x2o3())
    base = 3.0 * (n * n) * (a * a)
    degree3 = base * a
    degree4 = degree3 * a
    degree5 = degree4 * a

    {
      base * 1.7891679e-6 * f220 * g201,
      base * 1.7891679e-6 * f221 * g211,
      degree3 * 3.7393792e-7 * f321 * g310,
      degree3 * 3.7393792e-7 * f322 * g322,
      2.0 * degree4 * 7.3636953e-9 * f441 * g410,
      2.0 * degree4 * 7.3636953e-9 * f442 * g422,
      degree5 * 1.1428639e-7 * f522 * g520,
      degree5 * 1.1428639e-7 * f523 * g532,
      2.0 * degree5 * 2.1765803e-9 * f542 * g521,
      2.0 * degree5 * 2.1765803e-9 * f543 * g533
    }
  end

  defp inclination_terms(c, s) do
    c2 = c * c
    s2 = s * s
    f220 = 0.75 * (1.0 + 2.0 * c + c2)
    f221 = 1.5 * s2
    f321 = 1.875 * s * (1.0 - 2.0 * c - 3.0 * c2)
    f322 = -1.875 * s * (1.0 + 2.0 * c - 3.0 * c2)
    f441 = 35.0 * s2 * f220
    f442 = 39.375 * s2 * s2

    f522 =
      9.84375 * s * (s2 * (1.0 - 2.0 * c - 5.0 * c2) + 0.33333333 * (-2.0 + 4.0 * c + 6.0 * c2))

    f523 =
      s *
        (4.92187512 * s2 * (-2.0 - 4.0 * c + 10.0 * c2) + 6.56250012 * (1.0 + 2.0 * c - 3.0 * c2))

    f542 = 29.53125 * s * (2.0 - 8.0 * c + c2 * (-12.0 + 8.0 * c + 10.0 * c2))
    f543 = 29.53125 * s * (-2.0 - 8.0 * c + c2 * (12.0 + 8.0 * c - 10.0 * c2))
    {f220, f221, f321, f322, f441, f442, f522, f523, f542, f543}
  end

  defp eccentricity_terms(e) when e <= 0.65 do
    e2 = e * e
    e3 = e * e2

    {3.616 - 13.2470 * e + 16.2900 * e2, -19.302 + 117.3900 * e - 228.4190 * e2 + 156.5910 * e3,
     -18.9068 + 109.7927 * e - 214.6334 * e2 + 146.5816 * e3,
     -41.122 + 242.6940 * e - 471.0940 * e2 + 313.9530 * e3,
     -146.407 + 841.8800 * e - 1629.014 * e2 + 1083.4350 * e3,
     -532.114 + 3017.977 * e - 5740.032 * e2 + 3708.2760 * e3}
  end

  defp eccentricity_terms(e) do
    e2 = e * e
    e3 = e * e2

    g520 =
      if e > 0.715,
        do: -5149.66 + 29_936.92 * e - 54_087.36 * e2 + 31_324.56 * e3,
        else: 1464.74 - 4664.75 * e + 3763.64 * e2

    {-72.099 + 331.819 * e - 508.738 * e2 + 266.724 * e3,
     -346.844 + 1582.851 * e - 2415.925 * e2 + 1246.113 * e3,
     -342.585 + 1554.908 * e - 2366.899 * e2 + 1215.972 * e3,
     -1052.797 + 4758.686 * e - 7193.992 * e2 + 3651.957 * e3,
     -3581.690 + 16_178.110 * e - 24_462.770 * e2 + 12_422.520 * e3, g520}
  end

  defp high_order_terms(e) when e < 0.7 do
    e2 = e * e
    e3 = e * e2

    {-822.71072 + 4568.6173 * e - 8491.4146 * e2 + 5337.524 * e3,
     -853.66600 + 4690.2500 * e - 8624.7700 * e2 + 5341.4 * e3,
     -919.22770 + 4988.6100 * e - 9064.7700 * e2 + 5542.21 * e3}
  end

  defp high_order_terms(e) do
    e2 = e * e
    e3 = e * e2

    {-51_752.104 + 218_913.95 * e - 309_468.16 * e2 + 146_349.42 * e3,
     -40_023.880 + 170_470.89 * e - 242_699.48 * e2 + 115_605.82 * e3,
     -37_995.780 + 161_616.52 * e - 229_838.20 * e2 + 109_377.94 * e3}
  end

  def apply(nil, _t, no, _gsto, {m, _argp, _node}), do: {m, no}

  def apply({kind, longitude, rate, terms}, t, no, gsto, {_m, argp, node}) do
    step = if t >= 0.0, do: @step, else: -@step
    {xl, nm} = integrate({kind, rate, terms}, t, step, {0.0, longitude, no})
    theta = mod(gsto + t * @rotation)

    m =
      case kind do
        :synchronous -> xl - node - argp + theta
        :half_day -> xl - 2.0 * node + 2.0 * theta
      end

    {m, no + (nm - no)}
  end

  # Start at the epoch for every call. Pass refinement can query times in either
  # direction, so a previously propagated position must not affect any result.
  defp integrate({kind, rate, terms} = resonance, t, step, {at, li, ni}) do
    {ndot, derivative} = derivatives(kind, terms, at, li)
    ldot = ni + rate
    nddot = derivative * ldot
    span = t - at

    if abs(span) >= @step do
      integrate(
        resonance,
        t,
        step,
        {at + step, li + ldot * step + ndot * @step2, ni + ndot * step + nddot * @step2}
      )
    else
      {li + ldot * span + ndot * span * span * 0.5, ni + ndot * span + nddot * span * span * 0.5}
    end
  end

  defp derivatives(:synchronous, {del1, del2, del3}, _at, li) do
    a = li - 0.13130908
    b = 2.0 * (li - 2.8843198)
    c = 3.0 * (li - 0.37448087)

    {del1 * :math.sin(a) + del2 * :math.sin(b) + del3 * :math.sin(c),
     del1 * :math.cos(a) + 2.0 * del2 * :math.cos(b) + 3.0 * del3 * :math.cos(c)}
  end

  defp derivatives(:half_day, {argp, argpdot, terms}, at, li) do
    {d2201, d2211, d3210, d3222, d4410, d4422, d5220, d5232, d5421, d5433} = terms
    argp = argp + argpdot * at
    a = argp + argp + li - 5.7686396
    b = li - 5.7686396
    c = argp + li - 0.95240898
    d = -argp + li - 0.95240898
    e = argp + argp + (li + li) - 1.8014998
    f = li + li - 1.8014998
    g = argp + li - 1.0508330
    h = -argp + li - 1.0508330
    i = argp + (li + li) - 4.4108898
    j = -argp + (li + li) - 4.4108898

    ndot =
      d2201 * :math.sin(a) + d2211 * :math.sin(b) + d3210 * :math.sin(c) +
        d3222 * :math.sin(d) + d4410 * :math.sin(e) + d4422 * :math.sin(f) +
        d5220 * :math.sin(g) + d5232 * :math.sin(h) + d5421 * :math.sin(i) + d5433 * :math.sin(j)

    derivative =
      d2201 * :math.cos(a) + d2211 * :math.cos(b) + d3210 * :math.cos(c) +
        d3222 * :math.cos(d) + d5220 * :math.cos(g) + d5232 * :math.cos(h) +
        2.0 *
          (d4410 * :math.cos(e) + d4422 * :math.cos(f) + d5421 * :math.cos(i) +
             d5433 * :math.cos(j))

    {ndot, derivative}
  end

  defp mod(x), do: :math.fmod(x, twopi())
end
