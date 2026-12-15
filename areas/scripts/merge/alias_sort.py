import re,sys
def units(L,i,indent):
    # parse consecutive alias statements starting at i with given indent; return list of (name, lines) and end index
    out=[]
    while i<len(L) and L[i].startswith(indent+'alias '):
        start=i
        m=re.match(r'\s*alias ([\w.]+)',L[i]); name=m.group(1)
        if L[i].rstrip().endswith('{') or (L[i].rstrip().endswith(',') ):
            i+=1
            while i<len(L) and not re.match(r'\s*\}|\s*as: ',L[i]): i+=1
            i+=1
        else: i+=1
        out.append((name,L[start:i]))
    return out,i
for f in sys.argv[1:]:
    L=open(f).read().split('\n'); i=0; out=[]
    while i<len(L):
        m=re.match(r'(\s*)alias [A-Z]',L[i])
        if m:
            us,j=units(L,i,m.group(1))
            seen=set(); uniq=[]
            for n,ls in us:
                k='\n'.join(x.strip() for x in ls)
                if k in seen: continue
                seen.add(k); uniq.append((n,ls))
            def key(u):
                t=' '.join(x.strip() for x in u[1])[6:]
                m=re.match(r'([\w.]+)\.\{\s*(\w+)',t)
                return (m.group(1)+'.'+m.group(2) if m else re.match(r'[\w.]+',t).group(0)).lower()
            uniq.sort(key=key)
            for n,ls in uniq: out+=ls
            i=j
        else: out.append(L[i]); i+=1
    open(f,'w').write('\n'.join(out))
