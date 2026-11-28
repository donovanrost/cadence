defmodule Sgp4.DeepSpace.Periodics do
  @moduledoc false

  # Vallado AIAA 2006-6753: dscom, dpper, and the lunar-solar rates in dsinit.
  import Sgp4.Constants, only: [twopi: 0]

  @zns 1.19459e-5
  @znl 1.5835218e-4
  @zes 0.01675
  @zel 0.05490
  @pi :math.pi()

  def init(elements, l) do
    %{ecco: e, nodeo: node, argpo: argp, jd_epoch: jd, inclo: inclination} = elements
    # dscom uses days since 1900 Jan 0.5.
    day = jd - 2_415_020.0
    orbit = {l.cosio, l.sinio, :math.cos(argp), :math.sin(argp), e, 1.0 / l.no}
    {cn, sn} = {:math.cos(node), :math.sin(node)}
    sun = terms(orbit, {0.1945905, -0.98088458, 0.91744867, 0.39785416, cn, sn}, 2.9864797e-6)
    {moon_orientation, gamma} = lunar_orientation(day, cn, sn)
    moon = terms(orbit, moon_orientation, 4.7968065e-7)
    zmos = mod(6.2565837 + 0.017201977 * day)
    zmol = mod(4.7199672 + 0.22997150 * day - gamma)

    solar = harmonics(sun, e * e, @zes)
    lunar = harmonics(moon, e * e, @zel)
    rates = secular(sun, moon, e * e, inclination, l.sinio, l.cosio)
    {{zmos, solar, zmol, lunar}, rates}
  end

  defp lunar_orientation(day, cn, sn) do
    node = mod(4.5236020 - 9.2422029e-4 * day)
    snode = :math.sin(node)
    cnode = :math.cos(node)
    ci = 0.91375164 - 0.03568096 * cnode
    si = :math.sqrt(1.0 - ci * ci)
    sh = 0.089683511 * snode / si
    ch = :math.sqrt(1.0 - sh * sh)
    gamma = 5.8351514 + 0.0019443680 * day

    angle =
      gamma +
        :math.atan2(0.39785416 * snode / si, ch * cnode + 0.91744867 * sh * snode) - node

    {{:math.cos(angle), :math.sin(angle), ci, si, ch * cn + sh * sn, sn * ch - cn * sh}, gamma}
  end

  # The solar and lunar parts have the same algebra with different orbital orientation.
  defp terms({ci, si, cp, sp, e, inverse_motion}, {cg, sg, cgi, sgi, ch, sh}, strength) do
    a1 = cg * ch + sg * cgi * sh
    a3 = -sg * ch + cg * cgi * sh
    a7 = -cg * sh + sg * cgi * ch
    a8 = sg * sgi
    a9 = sg * sh + cg * cgi * ch
    a10 = cg * sgi
    a2 = ci * a7 + si * a8
    a4 = ci * a9 + si * a10
    a5 = -si * a7 + ci * a8
    a6 = -si * a9 + ci * a10

    x1 = a1 * cp + a2 * sp
    x2 = a3 * cp + a4 * sp
    x3 = -a1 * sp + a2 * cp
    x4 = -a3 * sp + a4 * cp
    x5 = a5 * sp
    x6 = a6 * sp
    x7 = a5 * cp
    x8 = a6 * cp

    e2 = e * e
    beta2 = 1.0 - e2
    beta = :math.sqrt(beta2)
    z31 = 12.0 * x1 * x1 - 3.0 * x3 * x3
    z32 = 24.0 * x1 * x2 - 6.0 * x3 * x4
    z33 = 12.0 * x2 * x2 - 3.0 * x4 * x4
    z1 = 3.0 * (a1 * a1 + a2 * a2) + z31 * e2
    z2 = 6.0 * (a1 * a3 + a2 * a4) + z32 * e2
    z3 = 3.0 * (a3 * a3 + a4 * a4) + z33 * e2
    s3 = strength * inverse_motion
    s4 = s3 * beta

    %{
      s1: -15.0 * e * s4,
      s2: -0.5 * s3 / beta,
      s3: s3,
      s4: s4,
      s5: x1 * x3 + x2 * x4,
      s6: x2 * x3 + x1 * x4,
      s7: x2 * x4 - x1 * x3,
      z1: z1 + z1 + beta2 * z31,
      z2: z2 + z2 + beta2 * z32,
      z3: z3 + z3 + beta2 * z33,
      z11: -6.0 * a1 * a5 + e2 * (-24.0 * x1 * x7 - 6.0 * x3 * x5),
      z12:
        -6.0 * (a1 * a6 + a3 * a5) +
          e2 * (-24.0 * (x2 * x7 + x1 * x8) - 6.0 * (x3 * x6 + x4 * x5)),
      z13: -6.0 * a3 * a6 + e2 * (-24.0 * x2 * x8 - 6.0 * x4 * x6),
      z21: 6.0 * a2 * a5 + e2 * (24.0 * x1 * x5 - 6.0 * x3 * x7),
      z22:
        6.0 * (a4 * a5 + a2 * a6) +
          e2 * (24.0 * (x2 * x5 + x1 * x6) - 6.0 * (x4 * x7 + x3 * x8)),
      z23: 6.0 * a4 * a6 + e2 * (24.0 * x2 * x6 - 6.0 * x4 * x8),
      z31: z31,
      z32: z32,
      z33: z33
    }
  end

  defp harmonics(s, e2, eccentricity) do
    {
      {2.0 * s.s1 * s.s6, 2.0 * s.s1 * s.s7},
      {2.0 * s.s2 * s.z12, 2.0 * s.s2 * (s.z13 - s.z11)},
      {-2.0 * s.s3 * s.z2, -2.0 * s.s3 * (s.z3 - s.z1),
       -2.0 * s.s3 * (-21.0 - 9.0 * e2) * eccentricity},
      {2.0 * s.s4 * s.z32, 2.0 * s.s4 * (s.z33 - s.z31), -18.0 * s.s4 * eccentricity},
      {-2.0 * s.s2 * s.z22, -2.0 * s.s2 * (s.z23 - s.z21)}
    }
  end

  defp secular(s, l, e2, inclination, si, ci) do
    {ses, sis, sls, sghs, shs} = rates(s, e2, @zns)
    {sel, sil, sll, sghl, shll} = rates(l, e2, @znl)

    {shs, shll} =
      if inclination < 5.2359877e-2 or inclination > @pi - 5.2359877e-2,
        do: {0.0, 0.0},
        else: {shs, shll}

    shs = if si == 0.0, do: shs, else: shs / si
    domdt = sghs - ci * shs + sghl

    {domdt, dnodt} =
      if si == 0.0, do: {domdt, shs}, else: {domdt - ci / si * shll, shs + shll / si}

    {ses + sel, sis + sil, sls + sll, domdt, dnodt}
  end

  defp rates(s, e2, frequency) do
    {s.s1 * frequency * s.s5, s.s2 * frequency * (s.z11 + s.z13),
     -frequency * s.s3 * (s.z1 + s.z3 - 14.0 - 6.0 * e2),
     s.s4 * frequency * (s.z31 + s.z33 - 6.0), -frequency * s.s2 * (s.z21 + s.z23)}
  end

  def perturb({zmos, solar, zmol, lunar}, t, {e, inclination, m, argp, node}) do
    {se, si, sl, sgh, sh} = periodic(solar, zmos + @zns * t, @zes)
    {le, li, ll, lgh, lh} = periodic(lunar, zmol + @znl * t, @zel)
    e = e + (se + le)
    pinc = si + li
    inclination = inclination + pinc
    pl = sl + ll
    pgh = sgh + lgh
    ph = sh + lh
    {sinip, cosip} = {:math.sin(inclination), :math.cos(inclination)}

    {m, argp, node} =
      if inclination >= 0.2 do
        ph = ph / sinip
        {m + pl, argp + (pgh - cosip * ph), node + ph}
      else
        lyddane({m, argp, node}, {pinc, pl, pgh, ph}, sinip, cosip)
      end

    if inclination < 0.0,
      do: {e, -inclination, m, argp - @pi, node + @pi},
      else: {e, inclination, m, argp, node}
  end

  defp periodic({{e2, e3}, {i2, i3}, {l2, l3, l4}, {g2, g3, g4}, {h2, h3}}, phase, ecc) do
    zf = phase + 2.0 * ecc * :math.sin(phase)
    s = :math.sin(zf)
    f2 = 0.5 * s * s - 0.25
    f3 = -0.5 * s * :math.cos(zf)

    {e2 * f2 + e3 * f3, i2 * f2 + i3 * f3, l2 * f2 + l3 * f3 + l4 * s, g2 * f2 + g3 * f3 + g4 * s,
     h2 * f2 + h3 * f3}
  end

  defp lyddane({m, argp, node}, {pinc, pl, pgh, ph}, si, ci) do
    sn = :math.sin(node)
    cn = :math.cos(node)
    alpha = si * sn + (ph * cn + pinc * ci * sn)
    beta = si * cn + (-ph * sn + pinc * ci * cn)
    old_node = mod(node)
    # Keep the signed node in improved mode and choose the nearest atan2 branch.
    new_node = :math.atan2(alpha, beta)

    node =
      cond do
        new_node < old_node - @pi -> new_node + twopi()
        new_node > old_node + @pi -> new_node - twopi()
        true -> new_node
      end

    xls = m + argp + ci * old_node + (pl + pgh - pinc * old_node * si)
    m = m + pl
    {m, xls - m - ci * node, node}
  end

  defp mod(x), do: :math.fmod(x, twopi())
end
