"""D5: rename leftover "host" vocabulary (settings owner kind, applications modules). Run from the repo root."""
import re, pathlib

def sub(path, pairs, regex=False):
    p = pathlib.Path(path)
    s = p.read_text()
    for a, b in pairs:
        n = re.subn(a, b, s) if regex else (s.replace(a, b), s.count(a))
        s = n[0]
        if n[1] == 0:
            raise SystemExit(f"{path}: no match for {a!r}")
    p.write_text(s)

L = "apps/cadence/lib/cadence/"
sub(L + "management/settings.ex", [('owner: %{kind: "host", label', 'owner: %{kind: "cadence", label')])
sub("apps/cadence_web/test/cadence_web/settings_sections_golden_test.exs", [('defp owner(%{kind: "host"})', 'defp owner(%{kind: "cadence"})')])
sub("apps/cadence_web/test/support/golden/settings_sections.json", [("a Cadence.Management.Settings host section", "a Cadence.Management.Settings section")])
sub(L + "applications/application_installations.ex", [
    ("ensure_host_scope", "ensure_installable_scope"),
    ("fetch_host_resource", "fetch_scope_resource"),
    ("_host_resource", "_scope_resource"),
    ("Host-owned lifecycle", "Cadence-owned lifecycle"),
])
sub(L + "applications/packet_bindings.ex", [
    ("endpoint_matches_host", "endpoint_matches_context"),
    (r"\bhost\b", "context"), (r"\b_host\b", "_context"),
    ("Host-owned persistence", "Cadence-owned persistence"),
], regex=True)
sub(L + "applications/spacecraft_configuration/application_inputs.ex", [(r"\bhost\b", "context")], regex=True)
sub(L + "applications/packet_input_definition.ex", [("host-owned validation", "Cadence-owned validation")])
sub(L + "applications/application_installation.ex", [("at one host scope", "at one scope")])
sub(L + "applications/application_installations/installation_row.ex", [("typed host scope", "typed scope")])
sub(L + "reads/app_status.ex", [("at one host scope", "at one scope")])
sub(L + "applications/status.ex", [("Host-standard", "Standard"), ("host-standard", "standard")])
