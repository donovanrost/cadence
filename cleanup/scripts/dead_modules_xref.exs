s = System.fetch_env!("XREF_OUT")
ours = ~w(cadence cadence_web cadence_simulator cadence_catalog ccsds sgp4 xtce)
{:ok, _} = :xref.start(:s, xref_mode: :functions)
:xref.set_default(:s, warnings: false, verbose: false)
for d <- Path.wildcard("_build/test/lib/*/ebin") do
  app = d |> Path.dirname() |> Path.basename()
  if app in ours,
    do: {:ok, _} = :xref.add_application(:s, String.to_charlist(Path.dirname(d)), name: String.to_atom(app)),
    else: :xref.add_directory(:s, String.to_charlist(d))
end
q = fn str -> {:ok, r} = :xref.q(:s, String.to_charlist(str)); r end
apps = Enum.map_join(ours, " + ", &"#{&1} : App")
ourmods = q.("(Mod) (#{apps})") |> MapSet.new()
# module-level call graph, excluding self-calls
called = q.("range ((Mod) E - (Mod) strict E)") |> MapSet.new()
called2 = q.("range (strict ME)") |> MapSet.new()
uncalled = ourmods |> MapSet.difference(called2) |> Enum.map(&inspect/1) |> Enum.sort()
_ = called
File.write!(Path.join(s, "uncalled_modules.txt"), Enum.join(uncalled, "\n"))
{:ok, unused} = :xref.analyze(:s, :exports_not_used)
skip = ~w(child_spec start_link init handle_call handle_cast handle_info terminate code_change handle_continue format_status impl_for impl_for! run call up down change perform)a
ue = unused
  |> Enum.filter(fn {m, f, _} -> m in ourmods and f not in skip and not String.starts_with?(Atom.to_string(f), "__") and f != :module_info end)
  |> Enum.map(fn {m, f, a} -> "#{inspect(m)}.#{f}/#{a}" end) |> Enum.sort()
File.write!(Path.join(s, "unused_exports.txt"), Enum.join(ue, "\n"))
IO.puts("our modules: #{MapSet.size(ourmods)}; modules with no caller from another module: #{length(uncalled)}; unused exports (filtered): #{length(ue)}")
