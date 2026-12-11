import re,sys
# Retargets 3-arg IngressTestSupport calls (raw, binding_set_id, version) to the 1-arg live form.
pat=re.compile(r'(Cadence\.IngressTestSupport\.process_and_persist_telemetry_ingress\()\s*([^,()]+?(?:\([^()]*\))?),\s*[\w.]+\.binding_set_id,\s*[\w.]+\.version\s*\)')
for p in sys.argv[1:]:
    s=open(p).read()
    n,c=pat.subn(lambda m:m.group(1)+m.group(2).strip()+')',s)
    print(p,c)
    open(p,'w').write(n)
