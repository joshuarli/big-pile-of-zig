"""jx.py OUT REPS JOBS BUILD...: an exit or loop control in a job while other jobs work, and `retry` in cleanup."""
import importlib.util, itertools, json, collections, os, sys, concurrent.futures as cf
s = importlib.util.spec_from_file_location("ign", "/home/user/w/life/ign/ign.py"); I = importlib.util.module_from_spec(s); s.loader.exec_module(I)
EFF = "[process, error, io, time, fs]"
W = "trap 'trap \"\" INT TERM; echo \"$1 told\" >words; exit 1' INT TERM\n: >started.$1\ni=0; while [ $i -lt 10 ]; do sleep 0.1; i=$((i+1)); done; echo \"$1 ends\" >words"
S = "trap 'trap \"\" INT TERM; echo \"$1 told\" >words; sleep 0.25; echo \"$1 cleaned\" >words; exit 1' INT TERM\n: >started.$1\ni=0; while [ $i -lt 10 ]; do sleep 0.1; i=$((i+1)); done; echo \"$1 ends\" >words"
D = "trap '' INT TERM\n: >started.$1\nsleep 1; echo \"$1 ends\" >words"
U = "while ! [ -e started.$1 ]; do sleep 0.01; done; sleep 0.05"
F = "echo \"$1 fails\" >words; exit 4"
T = 'n=$(cat tries$2 2>/dev/null || echo 0); n=$((n+1)); echo $n >tries$2; echo "try$2 $n" >words; [ $n -ge $1 ]'
H = {"w": W, "s": S, "d": D, "until": U, "f": F, "t": T, "n": "echo \"$1\" >words", "m": ": >started.$1"}
PRE = f'proc leave() {EFF} {{ exit 5 }}\nproc deep(n: Str) {EFF} {{ defer {{ note(n + " deep") }}; run ./w $n; note(n + " never") }}\n'
LEAVE = {
    "exit 0": "exit 0", "exit 5": "exit 5", "exit in a proc": "leave()", "exit in try": "let r = try { run true; if n == \"a\" { exit 5 } }",
    "exit with defer": 'defer { note("a d") }; errdefer { note("a e") }; exit 0', "defer fails": 'defer { run ./f a }; exit 0',
    "exit in defer": 'defer { exit 0 }; note("a on")', "exit in defer after a failure": "defer { exit 0 }; run ./f a",
    "exit in within": "let r = within 5s { run true; if n == \"a\" { exit 5 } }", "exit in a loop": "for i in [1, 2] { if i == 2 { exit 5 } }",
    "exit in a map": 'let l = ["x", "y"] |> par-map(jobs: 2) { |m| if m == "x" { exit 5 }; m } |> collect()',
    "break": 'for i in [1, 2, 3] { if i == 2 { break }; note("a round") }', "continue": 'for i in [1, 2] { if i == 1 { continue }; note("a round") }',
    "fails": "run ./f a", "print exit": 'print "a says"; exit 5',
}
WORK = {
    "run": 'run ./w $n; note(n + " after")', "slow": 'run ./s $n; note(n + " after")', "deaf": 'run ./d $n; note(n + " after")',
    "text": 'let t = run.text ./w $n ?; note(n + " after")', "status": 'let t = run.status ./w $n; note(n + " after")',
    "stream": 'for l in run.stream --text ./w $n { note(l) }; note(n + " after")', "sleep": 'run ./m $n; time.sleep(1s); note(n + " after")',
    "spawn": 'let c = spawn run ./w $n ?; let r = wait c ?; note(n + " after")', "pipe": 'run ./w $n | run cat; note(n + " after")',
    "proc": 'deep(n)', "map": 'let l = [n + "1", n + "2"] |> par-map(jobs: 2) { |m| run ./w $m; m } |> collect(); note(n + " after")',
    "within": 'let r = within 5s { run ./w $n; note(n + " in") }; note(n + " after")', "loop": 'run ./m $n; for i in ['+', '.join('1'*100)+'] { time.sleep(10ms) }; note(n + " after")',
}
ENDS = 'errdefer { note("errdefer") }\ndefer { note("defer") }\n'
CTX = {
    "body": ENDS + 'MAP\nnote("after map")\n', "defer": 'defer { note("last") }\ndefer { MAP; note("after map") }\nnote("body")\n',
    "try": ENDS + 'let r = try { MAP }\nnote("after map")\n', "proc": f'proc p() {EFF} {{ defer {{ note("p d") }}; MAP; note("after map") }}\n' + ENDS + 'p()\nnote("after p")\n',
    "within": ENDS + 'let r = within 5s { MAP; note("after map") }\nnote("on")\n', "defer after failure": 'defer { MAP; note("after map") }\nrun ./f x\n',
}
HOOK = f'on TERM {EFF} {{ note("hook")@ }}\n'
RETRY = {
    "command": ("run ./t 3", ""), "text": ("let t = run.text ./t 3 ?", ""), "never": ("run ./t 9", ""), "defer in it": ('defer { run ./n r-d }; run ./t 3', ""),
    "fails in its defer": ("defer { run ./t 3 }; run ./n r", ""), "errdefer in it": ('errdefer { run ./n r-e }; run ./t 3', ""), "read": ('let x = p"none".read_text()?', ""),
    "slow": ("run ./w a; run ./t 3", "a"), "map": ('let l = ["a", "b"] |> par-map(jobs: 2) { |n| if n == "a" { run ./t 3 a } else { run ./n b }; n } |> collect()', ""), "exit": ('run ./n r; run true; if "a" == "a" { exit 0 }', ""), "nested": ("retry [1ms] { run ./t 5 }", ""),
    "within": ("let q = within 5s { run ./t 3 } ?", ""),
}
RCTX = {
    "defer": 'defer { note("last") }\ndefer { retry [DELAYS] { BODY }; note("after") }\nnote("body")\n',
    "defer after failure": 'defer { note("last") }\ndefer { retry [DELAYS] { BODY }; note("after") }\nrun ./f x\n',
    "defer, value": 'defer { let r = try { retry [DELAYS] { BODY } }; if r is Err(_) { note("Err") } else { note("Ok") } }\nnote("body")\n',
    "proc in defer": f'proc p() {EFF} {{ defer {{ note("p d") }}; retry [DELAYS] {{ BODY }}; note("p after") }}\ndefer {{ p(); note("after") }}\nnote("body")\n',
    "errdefer": 'errdefer { retry [DELAYS] { BODY }; note("after") }\nrun ./f x\n', "body": 'defer { note("last") }\nretry [DELAYS] { BODY }\nnote("after")\n',
    "exit then defer": 'defer { note("last") }\ndefer { retry [DELAYS] { BODY }; note("after") }\nexit 0\n',
    "proc defer": f'proc p() {EFF} {{ defer {{ retry [DELAYS] {{ BODY }}; note("p d") }}; note("p") }}\nlet r = try {{ p() }}\nnote("after")\n',
    "in an attempt": 'defer { note("last") }\nretry [1ms] { defer { retry [DELAYS] { BODY }; run ./n after }; run ./n attempt }\nnote("end")\n',
}


def cases():
    for (l, leave), (w, work), (c, ctx) in itertools.product(LEAVE.items(), WORK.items(), CTX.items()):
        if c != "body" and w not in ("run", "deaf", "sleep", "map"): continue
        if c in ("within", "defer after failure") and l not in ("exit 0", "exit 5", "exit in defer", "break"): continue
        for sig in (None, "TERM", "hook") if w in ("run", "sleep") and l in ("exit 0", "exit 5", "exit with defer", "break", "exit in defer") and c in ("body", "defer") else (None,):
            wait = "run ./until b1" if w == "map" else "run ./until b"
            hold = "; time.sleep(400ms)" if sig else ""
            code = f'let l = ["a", "b", "c"] |> par-map(jobs: 2) {{ |n| if n == "a" {{ {wait}{hold}; {leave} }} else {{ {work} }}; n }} |> collect()'
            yield ("exit", l, w, "none", c, sig or "-"), PRE + (HOOK.replace("@", "") if sig == "hook" else "") + ctx.replace("MAP", code), H, ("TERM", ["b"]) if sig else None
    for (b, (body, who)), (c, ctx) in itertools.product(RETRY.items(), RCTX.items()):
        for delays in ("", "1ms, 1ms", "1ms, 1ms, 1ms", "300ms, 1ms"):
            for sig in (None, "TERM", "hook", "hook exits") if delays == "300ms, 1ms" and b in ("command", "never", "read", "defer in it", "slow") else (None,):
                h = dict(H); starts = ["a"] if who else ["r"]
                src = ctx.replace("DELAYS", delays).replace("BODY", ('run ./m r; ' if sig and not who else "") + body)
                yield ("retry", b, c, "none", delays, sig or "-"), {"hook": HOOK.replace("@", ""), "hook exits": HOOK.replace("@", "; exit 6")}.get(sig, "") + src, h, ("TERM", starts) if sig else None


if __name__ == "__main__":
    out, reps, jobs, *builds = sys.argv[1:]
    todo = [(b, *c) for c in cases() for b in builds for _ in range(int(reps))]
    for t in todo:
        for text in t[3].values(): I.made(text)
    res = collections.defaultdict(list)
    with cf.ThreadPoolExecutor(int(jobs)) as pool:
        for t, r in zip(todo, pool.map(lambda t: I.run(*t), todo)): res[t[1], os.path.basename(t[0])].append(r)
    with open(out, "w") as f:
        for (key, b), rs in res.items():
            f.write(json.dumps([key, b, [[list(k), n] for k, n in collections.Counter(r[0] for r in rs).most_common()], rs[0][1][:400]]) + "\n")
    print(len(todo), "runs")
