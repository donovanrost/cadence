import subprocess,re,sys,os
# usage: alias_scan.py <head-side manifest(s) comma> <merge-side manifest(s) comma> [--apply]
apply='--apply' in sys.argv
def load(ms):
    r=[]
    for m in ms.split(','):
        for l in open(m):
            l=l.split('#')[0].strip()
            if '->' in l: a,b=[x.strip() for x in l.split('->')]; r.append((a,b))
    return r
def mapper(rules):
    def f(n):
        best=None
        for a,b in rules:
            if a.endswith('.*'):
                pa,pb=a[:-2],b[:-2]
                if n==pa or n.startswith(pa+'.'):
                    if best is None or len(pa)>len(best[0]): best=(pa,pb)
            elif n==a: return b
        return best[1]+n[len(best[0]):] if best else n
    return f
map_head=mapper(load(sys.argv[2]))   # HEAD-side aliases need the merge-side renames
map_merge=mapper(load(sys.argv[1]))  # merge-side aliases need the head-side renames
def aliases(text):
    out=[]
    for m in re.finditer(r'^\s*alias ([\w.]+)\.\{([^}]*)\}', text, flags=re.M):
        for p in m.group(2).split(','):
            p=p.strip()
            if p: out.append((m.group(1)+'.'+p,None))
    for m in re.finditer(r'^\s*alias ([\w.]+)(?:, as: (\w+))?\s*$', text, flags=re.M):
        out.append((m.group(1),m.group(2)))
    for m in re.finditer(r'^\s*alias ([\w.]+),\s*\n\s*as: (\w+)\s*$', text, flags=re.M):
        out.append((m.group(1),m.group(2)))
    return out
def code_only(t):
    t=re.sub(r'"""[\s\S]*?"""','""',t); t=re.sub(r'"(\\.|[^"\\])*"','""',t); t=re.sub(r'#.*','',t)
    t=re.sub(r'^\s*(alias|defmodule)\b.*$','',t,flags=re.M)
    return t
def show(ref,p):
    try: return subprocess.check_output(['git','show',f'{ref}:{p}'],stderr=subprocess.DEVNULL).decode()
    except subprocess.CalledProcessError: return None
base=subprocess.check_output(['git','merge-base','HEAD','MERGE_HEAD']).decode().strip()
def renames(ref):
    d={}
    for l in subprocess.check_output(['git','diff','-M','--name-status',base,ref]).decode().splitlines():
        p=l.split('\t')
        if p[0].startswith('R'): d[p[1]]=p[2]
    return d
rH,rM=renames('HEAD'),renames('MERGE_HEAD')
changed=set(subprocess.check_output(['git','diff','--cached','--name-only','HEAD']).decode().split())
changed|=set(subprocess.check_output(['git','diff','--cached','--name-only','MERGE_HEAD']).decode().split())
pairs={}
for b in set(rH)|set(rM):
    pairs.setdefault(rH.get(b,b),(rH.get(b,b),rM.get(b,b))); pairs.setdefault(rM.get(b,b),(rH.get(b,b),rM.get(b,b)))
total=0
for cur in sorted(changed):
    if not cur.endswith(('.ex','.exs')) or not os.path.exists(cur): continue
    hp,mp=pairs.get(cur,(cur,cur))
    text=open(cur).read(); code=code_only(text)
    have=aliases(text); short_have={a or f.split('.')[-1] for f,a in have}
    cands=[]
    for ref,p,mp_ in (('HEAD',hp,map_head),('MERGE_HEAD',mp,map_merge)):
        t=show(ref,p)
        if t: cands+= [(mp_(f),a) for f,a in aliases(t)]
    add=[]
    for full,asn in cands:
        short=asn or full.split('.')[-1]
        if short in short_have: continue
        if not re.search(r'(?<![\w.:%])'+re.escape(short)+r'(?![\w])', code) and not re.search(r'%'+re.escape(short)+r'\{', code): continue
        add.append((full,asn)); short_have.add(short)
    for full,asn in add:
        total+=1; print(f"{cur}: + alias {full}"+(f", as: {asn}" if asn else ""))
    if apply and add:
        L=text.split('\n')
        idx=[i for i,l in enumerate(L) if re.match(r'\s+alias [A-Z]',l)]
        indent=re.match(r'(\s+)',L[idx[0]]).group(1) if idx else '  '
        if not idx:
            # after defmodule line
            idx=[next(i for i,l in enumerate(L) if l.startswith('defmodule'))]
        for full,asn in add:
            line=f"{indent}alias {full}"+(f", as: {asn}" if asn else "")
            al=[i for i,l in enumerate(L) if re.match(r'\s+alias [A-Z]',l) and l.startswith(indent+'alias')]
            pos=next((i for i in al if re.match(r'\s+alias ([\w.]+)',L[i]).group(1)>full), None)
            if pos is None:
                pos=(al[-1]+1) if al else idx[0]+1
                while pos<len(L) and L[pos].startswith(indent+' ') and L[pos].strip(): pos+=1
                if pos<len(L) and L[pos].strip()=='}': pos+=1
            L.insert(pos,line)
        open(cur,'w').write('\n'.join(L))
print("missing aliases:",total)
