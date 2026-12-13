import re,glob,os,collections,sys
import os
base=os.path.join(os.path.dirname(os.path.abspath(__file__)),"../../../apps/cadence")
order=['platform','management','data','control','reads','root']
allowed={'platform':{'platform'},'management':{'management','platform'},'data':{'data','platform'},'control':{'control','management','data','platform'},'reads':{'reads','control','management','data','platform'},'root':set(order)}
def layers(s):
    s=s.replace('Cadence.BootIsolation','')
    ls=set(l.lower() for l in re.findall(r'Cadence\.(Platform|Management|Control|Data|Reads)\.',s))
    if re.search(r'\bCadence\.(ExtensionCatalog|RootComposition|Application|Smoke)\b|Mix\.Tasks\.Cadence|Cadence\.Application',s): ls.add('root')
    return ls
sup={}
for p in glob.glob(base+"/test/support/**/*.ex",recursive=True):
    s=open(p).read()
    if 'defmodule Cadence.BootIsolation' in s: continue
    for m in re.finditer(r'^defmodule\s+([\w.]+)',s,re.M): sup[m.group(1)]=(p,s)
suplay={m:layers(s) for m,(p,s) in sup.items()}
def need(ls):
    ls=ls&set(order)
    if 'root' in ls: return 'root'
    if 'reads' in ls: return 'reads'
    if 'control' in ls or {'management','data'}<=ls: return 'control'
    if 'data' in ls: return 'data'
    if 'management' in ls: return 'management'
    return 'platform'
def supneed(m,seen=None):
    seen=seen or set()
    if m in seen: return set()
    seen.add(m)
    ls=set(suplay[m]); s=sup[m][1]
    # alias-aware: a reference counts when the full module name appears, or `alias <full>` then last segment
    for o in sup:
        if o==m: continue
        seg=o.split('.')[-1]
        if re.search(re.escape(o)+r'\b',s) or (re.search(r'alias\s+[\w.]*'+re.escape(seg)+r'\b',s) and re.search(r'\b'+seg+r'\b',s)):
            ls|=supneed(o,seen)
    return ls
supl={m:supneed(m) for m in sup}
rows=[];cnt=collections.Counter()
for layer in ['platform','management','data','control','reads','integration']:
    for p in sorted(glob.glob(f"{base}/test/cadence/{layer}/**/*.exs",recursive=True)):
        s=open(p).read(); d=layers(s)
        for m,(sp,ss) in sup.items():
            seg=m.split('.')[-1]
            if re.search(re.escape(m)+r'\b',s) or (re.search(r'alias\s+[\w.]*'+re.escape(seg)+r'\b',s) and re.search(r'\b'+seg+r'\b',s)) or re.search(r'\b'+seg+r'\b',s) and re.search(r'(import|use|alias)\s+[\w.]*'+re.escape(seg),s):
                d|=supl[m]
        home=need(d)
        cur=layer if layer!='integration' else 'root'
        target=cur if order.index(home)<=order.index(cur) else home
        # a test already in `cur` stays if everything it needs is allowed there
        if not (d&set(order))<=allowed[cur]: target=home
        else: target=cur
        rows.append((layer,os.path.relpath(p,base),target)); cnt[(layer,target)]+=1
for k,v in sorted(cnt.items()): print(k,v)
tot=collections.Counter(t for _,_,t in rows); print(tot, sum(tot.values()))
open(sys.argv[1],"w").write("current_dir\tfile\thome_app\n"+"\n".join("\t".join(r) for r in rows)+"\n")
# support homes
sh=collections.Counter(); srows=[]
for m,(p,s) in sorted(sup.items()):
    h=need(supl[m]); sh[h]+=1; srows.append((os.path.relpath(p,base),m,h,",".join(sorted(supl[m]&set(order)))))
print(sh)
open(sys.argv[2],"w").write("file\tmodule\thome_app\tneeds\n"+"\n".join("\t".join(r) for r in srows)+"\n")
