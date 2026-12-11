#!/usr/bin/env python3
"""E4: replace per-module copies of blank_to_nil / maybe_put / optional_string with
Cadence.Platform.Params. Run from the repo root. Only exact-body copies are touched."""
import glob, re, subprocess, sys

ROOTS = ["apps/cadence/lib", "apps/cadence_web/lib"]

BLANK_A = [
    ['  defp blank_to_nil(value) when is_binary(value) and value != "", do: value',
     '  defp blank_to_nil(_value), do: nil'],
    ['  defp blank_to_nil(value) when value in [nil, ""], do: nil',
     '  defp blank_to_nil(value) when is_binary(value), do: value',
     '  defp blank_to_nil(_value), do: nil'],
]
EMPTY_B = [
    ['  defp blank_to_nil(""), do: nil', '  defp blank_to_nil(value), do: value'],
    ['  defp blank_to_nil(""), do: nil', '  defp blank_to_nil(reason), do: reason'],
    ['  defp blank_to_nil(""), do: nil', '  defp blank_to_nil(nil), do: nil',
     '  defp blank_to_nil(value), do: value'],
]
MAYBE = [
    ['  defp maybe_put(map, _key, nil), do: map', '  defp maybe_put(map, key, value), do: Map.put(map, key, value)'],
    ['  defp maybe_put(acc, _key, nil), do: acc', '  defp maybe_put(acc, key, value), do: Map.put(acc, key, value)'],
    ['  defp maybe_put(policy, _key, nil), do: policy', '  defp maybe_put(policy, key, value), do: Map.put(policy, key, value)'],
]
OPT1 = re.compile(r'  defp optional_string\(nil\), do: nil\n  defp optional_string\((\w+)\) when is_binary\(\1\) and \1 != "", do: \1\n  defp optional_string\(_\w+\), do: raise\(ArgumentError, "([^"]*)"\)\n')
OPT2 = re.compile(r'  defp optional_string\(nil, _field\), do: nil\n  defp optional_string\((\w+), _field\) when is_binary\(\1\) and \1 != "", do: \1\n  defp optional_string\(_\w+, field\), do: raise\(ArgumentError, "#\{field\} must be a string"\)\n')

def remove(text, clauses):
    blk = "\n".join(clauses) + "\n"
    if blk not in text:
        return text, False
    return text.replace(blk, "", 1), True

def add_import(text, spec):
    line = f"  import Cadence.Platform.Params, only: [{spec}]\n"
    uses = list(re.finditer(r'^  use [^\n]*(?:\n    [^\n]*)*\n', text, re.M))
    if uses:
        e = uses[-1].end()
        return text[:e] + "\n" + line + text[e:]
    m = re.search(r'^  (?:import|alias|require) ', text, re.M)
    if m:
        return text[:m.start()] + line + text[m.start():]
    m = re.search(r'@moduledoc (?:false|""".*?""")\n', text, re.S)
    return text[:m.end()] + "\n" + line + text[m.end():]

changed = []
for root in ROOTS:
    for path in glob.glob(f"{root}/**/*.ex", recursive=True):
        if path.endswith("platform/params.ex"):
            continue
        t = orig = open(path).read()
        imports = []
        for c in BLANK_A:
            t, ok = remove(t, c)
            if ok: imports.append("blank_to_nil: 1")
        for c in EMPTY_B:
            t, ok = remove(t, c)
            if ok:
                imports.append("empty_string_to_nil: 1")
                t = re.sub(r'\bblank_to_nil\(', 'empty_string_to_nil(', t)
        for c in MAYBE:
            t, ok = remove(t, c)
            if ok: imports.append("maybe_put: 3")
        wrappers = []
        m = OPT1.search(t)
        if m:
            wrappers.append(f'  defp optional_string(value), do: optional_string!(value, "{m.group(2)}")\n')
            t = t[:m.start()] + "@@OPT@@" + t[m.end():]
        m = OPT2.search(t)
        if m:
            wrappers.append('  defp optional_string(value, field), do: optional_string!(value, "#{field} must be a string")\n')
            t = t[:m.start()] + "@@OPT@@" + t[m.end():]
        if wrappers:
            t = t.replace("@@OPT@@", wrappers[0])
            imports.append("optional_string!: 2")
        if t == orig: continue
        # collapse blank-line runs left behind
        t = re.sub(r'\n\n\n+', '\n\n', t)
        t = re.sub(r'\n\n(\s*end\n)', r'\n\1', t)
        t = add_import(t, ", ".join(sorted(set(imports))))
        open(path, "w").write(t)
        changed.append(path)
print("\n".join(changed)); print(len(changed), "files", file=sys.stderr)
