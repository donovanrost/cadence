import re,glob,collections,sys
import os
root=os.path.join(os.path.dirname(os.path.abspath(__file__)),"../../../apps")
pat=re.compile(r'Application\.(get_env|fetch_env!?|compile_env!?|put_env|delete_env)\(\s*(:\w+|[@\w.]+)\s*,\s*(:\w+|[@\w.]+)')
def layer(p):
    m=re.search(r'lib/cadence/(platform|management|control|data|reads)/',p)
    if m: return m.group(1)
    if '/lib/cadence_web/' in p or 'cadence_web/lib' in p: return 'web'
    if 'cadence_simulator' in p: return 'sim'
    if '/lib/mix/' in p: return 'mix'
    if '/lib/cadence/' in p: return 'composition'
    return 'other'
keys=collections.defaultdict(lambda: collections.defaultdict(set))
apps=collections.Counter()
for p in glob.glob(root+"/*/lib/**/*.ex",recursive=True):
    s=open(p).read()
    for m in pat.finditer(s):
        apps[(layer(p),m.group(2))]+=1
        if m.group(2)==':cadence':
            keys[m.group(3)][layer(p)].add(m.group(1))
print("apps read by layer:",sorted(apps.items()))
print(len(keys),"keys under :cadence in lib")
multi=0
for k,v in sorted(keys.items()):
    ls=sorted(v)
    if len(ls)>1: multi+=1
    print(k, ",".join(ls))
print("multi-layer keys",multi)
