import sys,os,collections
rows=[l.rstrip('\n').split('\t') for l in open('/tmp/x.tsv')][1:]
moves=[]
dests=collections.Counter()
for kind,path,need,now in rows:
    parts=path.split('/')
    if kind=='test' and parts[0]=='plane_test':
        layer=parts[1]; rest='/'.join(parts[2:])
        dest = path if need==layer else f'plane_test/{need}/{layer}/{rest}'
    elif kind=='test':
        layer=parts[2]; rest='/'.join(parts[3:])
        if layer=='integration': dest=f'test/cadence/{need}/integration/{rest}'
        elif need==layer: dest=path
        else: dest=f'test/cadence/{need}/{layer}/{rest}'
    else:
        rest=path[len('test/support/'):]
        if rest.startswith(need+'/'): dest=path
        else: dest=f'test/support/{need}/{rest}'
    dests[dest]+=1
    if dest!=path: moves.append((path,dest))
dup=[d for d,c in dests.items() if c>1]
assert not dup,dup
with open('/private/tmp/claude-501/ts/moves.tsv','w') as f:
    for a,b in moves: f.write(f'{a}\t{b}\n')
print(len(moves),'moves')
c=collections.Counter()
for kind,path,need,now in rows: c[(kind,need)]+=1
for k,v in sorted(c.items()): print(k,v)
