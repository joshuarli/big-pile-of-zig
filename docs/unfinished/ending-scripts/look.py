import collections, json, sys
"""look.py N REF NEW FILE...: compares. A stopped job's own `defer` words ("b deep") are meant to come on ZXSH only"""
n, a, b, *fs = sys.argv[1:]; R = collections.defaultdict(dict)
for f in fs:
    for l in open(f):
        k, t, o, e = json.loads(l); q = R[tuple(k)].setdefault(t, [set(), e]); q[0] |= {(str(x[0][0]), tuple(x[0][1])) for x in o}
def canon(s): return {(st, tuple(sorted(x for x in w if not x.endswith(" deep")))) for st, w in s}
g = collections.defaultdict(list)
for k, v in R.items():
    r, z = v[a][0], v[b][0]
    g["same" if r & z else "same but order or a stopped job's defer" if canon(r) & canon(z) else "refused" if "unsupported" in v[b][1] else "WRONG 0" if any(s == "0" for s, _ in z) and not any(s == "0" for s, _ in r)
      else "hang" if any(s == "HANG" for s, _ in z) else "status" if {s for s, _ in z} != {s for s, _ in r} else "words"].append(k)
print({k: len(v) for k, v in g.items()})
for kind, ks in g.items():
    if kind.startswith("same"): continue
    print("==", kind)
    if kind == "refused": print("  ", collections.Counter(R[k][b][1].splitlines()[0][:120] for k in ks).most_common()); continue
    for k in ks[:int(n)]: print("  ", *k, "\n      ", a, sorted(R[k][a][0])[:2], "\n      ", b, sorted(R[k][b][0])[:2])
