"""nm.py OUT JOBS BUILD...: a second signal and an exit in nested maps"""
import sys, itertools, json, subprocess, tempfile, os, collections, concurrent.futures as cf
K = 'run sh -c r"kill -TERM $PPID; sleep 0.3; echo {}"'
P = 'let q{0} = run sh -c r"kill -TERM $PPID; sleep 0.3; echo {0}" | run cat'
def m(item, jobs, name, other="run sleep 0.15"):
    return f'let {name} = [1, 2] |> par-map(jobs: {jobs}) {{ |n| if n == 1 {{\n{item}\n}} else {{ {other} }}; n }} |> collect()'
def cases():
    for n in (0, 5):
        ways = {"exit": f"exit {n}", "proc": f"leave{n}()", "within": f"let w = within 5s {{ run true; if n == 1 {{ exit {n} }} }}", "inner 2": m(f"exit {n}", 2, "i"), "inner 1": m(f"exit {n}", 1, "i"),
                "inner in defer": "defer { " + m(f"exit {n}", 2, "i") + " }\nprint \"item\"", "defer": f"defer {{ exit {n} }}\nprint \"item\"", "defer after fail": f"defer {{ exit {n} }}\nrun false",
                "inner inner": m(m(f"exit {n}", 2, "k"), 2, "i"), "loop": f"for i in [1, 2] {{ if i == 2 {{ exit {n} }} }}"}
        for (w, way), sig, first, hook, jobs, last in itertools.product(ways.items(), ("no", "before", "before direct", "other", "defer", "defer pipe", "inner other"), ("end", "TERM", "fail", "exit 0", "body"), ("no", "hook", "hook exit"), (2,), ("", "exit 0")):
            if first == "body" and last: continue
            other = "run sleep 0.15"
            item = way
            if sig == "before": item = P.format("x") + "\n" + way
            elif sig == "before direct": item = K.format("x") + "\n" + way
            elif sig == "other": item, other = "run sleep 0.1\n" + way, K.format("o")
            elif sig == "defer": item = "defer { " + K.format("d") + " }\n" + way
            elif sig == "defer pipe": item = "defer { " + P.format("d") + " }\n" + way
            elif sig == "inner other":
                if "inner" not in w: continue
                item = way.replace("run sleep 0.15", K.format("o"), 1)
            mp = m(item, jobs, "l", other)
            h = {"no": "", "hook": 'on TERM [process, fs, error, io, time, net] { print "hook"; let _ = 0 }\n', "hook exit": 'on TERM [process, fs, error, io, time, net] { print "hook"; exit 6 }\n'}[hook]
            pre = f'proc leave{n}() [process, fs, error, io, time, net] {{ exit {n} }}\n' * (w == "proc") + h + ('defer { print "g"; ' + last + ' }\nerrdefer { print "ge" }\n')
            begin = {"end": "", "TERM": K.format("m"), "fail": "run false", "exit 0": "exit 0", "body": ""}[first]
            src = pre + (mp + '\nprint "after"\n' if first == "body" else f'defer {{\nprint "d"\n{mp}\nprint "d after"\n}}\n{begin}\nprint "body"\n')
            yield (n, w, sig, first, hook, last), src
def one(b, src):
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "s.xsh"); open(p, "w").write(src)
        r = subprocess.run([b, p], cwd=d, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30, errors="replace")
        return r.returncode, tuple(r.stdout.split()), r.stderr[:160]
if __name__ == "__main__":
    out, jobs, *bs = sys.argv[1:]; cs = list(cases()); print(len(cs), flush=True)
    with cf.ThreadPoolExecutor(int(jobs)) as ex:
        f = {(k, b): ex.submit(one, b, s) for k, s in cs for b in bs}
        res = {k: v.result() for k, v in f.items()}
        c = collections.Counter(); again = []
        for k, s in cs:
            a, z = res[k, bs[0]], res[k, bs[1]]
            if a[0] != z[0] or sorted(a[1]) != sorted(z[1]): again.append((k, s))
        g = {(k, b, i): ex.submit(one, b, s) for k, s in again for b in bs for i in range(3)}
        with open(out, "w") as o:
            for k, s in again:
                A = {(r[0], tuple(sorted(r[1]))) for r in [res[k, bs[0]]] + [g[k, bs[0], i].result() for i in range(3)]}
                Z = {(r[0], tuple(sorted(r[1]))) for r in [res[k, bs[1]]] + [g[k, bs[1], i].result() for i in range(3)]}
                if A & Z: c["same or chance"] += 1; continue
                sa, sz = {x[0] for x in A}, {x[0] for x in Z}
                kind = "refused" if "unsupported" in res[k, bs[1]][2] else "WRONG 0" if 0 in sz and 0 not in sa else "crash" if sz & {134, 70, -6, -11} else "status" if sa != sz else "words"
                c[kind] += 1; o.write(json.dumps([kind, k, sorted(A), sorted(Z), res[k, bs[1]][2], res[k, bs[0]][2], s]) + "\n")
        print(len(cs) - len(again), "same", c)
