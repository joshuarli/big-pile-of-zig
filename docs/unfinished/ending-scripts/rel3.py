"""rel.py SEED COUNT JOBS OUT RUST BUILD...: leaves nested blocks in every way, with cleanups on the way that fail. No signals."""
import sys, random, json, subprocess, tempfile, os, collections, concurrent.futures as cf
EFF = "[process, fs, error, io, time, env]"
R = 'if {n} is Err(_) {{ print "{n} err" }} else {{ print "{n} ok" }}'
# name: (kind, before, open, close lines)
S = {
 "if": ("b", "", "if true {", ["}"]), "else": ("b", "", 'if false { print "no" } else {', ["}"]), "match": ("b", "", "match 1 { else => {", ["} }"]),
 "if let": ("b", "", "if let 1 = 1 {", ["}"]), "cd": ("b", "", 'cd (p".") {', ["}"]), "env": ("b", "", 'env ({A: "1"}) {', ["}"]), "tempdir": ("b", "", "tempdir @ {", ["}"]),
 "with": ("b", "", 'with @ = fs.open_root(p".")? {', ["}"]), "ctx": ("b", "", 'ctx "c" {', ["}"]),
 "if value": ("b", "", "let @ = if true {", ["1", "} else { 2 }"]), "match value": ("b", "", "let @ = match 1 { else => {", ["1", "} }"]), "cd value": ("b", "", 'let @ = cd (p".") {', ["1", "}"]),
 "env value": ("b", "", 'let @ = env ({A: "1"}) {', ["1", "}"]), "ctx value": ("b", "", 'let @ = ctx "c" {', ["1", "}"]),
 "for": ("l", "", "for _ in [1, 2] {", ["}"]), "range": ("l", "", "for _ in range(2) {", ["}"]), "index": ("l", "", "for @, _ in [1] {", ["}"]), "text": ("l", "", 'for _ in "ab" {', ["}"]),
 "stage": ("l", "", "for _ in [1, 2] |> map { |n| n } {", ["}"]), "queue": ("l", "", "for _ in [1].to_queue() {", ["}"]), "lines": ("l", "", 'for _ in run.stream --text sh -c r"echo a; echo b" {', ["}"]),
 "while": ("l", "var @w = 0", "while @w < 2 {\n@w += 1", ["}"]), "loop": ("l", "", "loop {", ["break", "}"]), "producer": ("l", "", "for _ in made() {", ["}"]),
 "try": ("b", "", "let @: Result[Unit] = try {", ["}", R]), "try ?": ("b", "", "let @: Result[Unit] = try {", ["}", "@?"]), "try value": ("b", "", "let @: Result[Int] = try {", ["1", "}", R]), "try drop": ("b", "", "let _: Result[Unit] = try {", ["}"]),
 "retry": ("b", "", "let @: Result[Unit] = retry [1ms] {", ["}", R]), "retry ?": ("b", "", "let @ = retry [1ms] {", ["} ?"]), "retry once": ("b", "var @n = 0", "let @: Result[Unit] = retry [1ms, 1ms] {\n@n += 1\nif @n > 1 { print \"again\" } else {", ["let _ = 0", "}", "}", R]),
 "retry first": ("b", "var @n = 0", "let @ = retry [1ms] {\n@n += 1\nif @n == 1 { run false }", ["}  ?"]),
 "within": ("b", "", "let @: Result[Unit] = within 9s {", ["}", R]), "within ?": ("b", "", "let @ = within 9s {", ["} ?"]), "within bare": ("b", "", "within 9s {", ["}"]), "within value": ("b", "", "let @: Result[Int] = within 9s {", ["1", "}", R]),
 "map": ("j", "", "let @ = [1] |> map { |n| if n == 1 {", ["}; n } |> collect()"]), "each": ("j", "", "[1] |> each { |n| if n == 1 {", ["} }"]), "fold": ("j", "", "let @ = [1] |> fold(0) { |a, n| if n == 1 {", ["}; a }"]),
 "any": ("j", "", "let @ = [1] |> any { |n| if n == 1 {", ["}; true }"]), "sort": ("j", "", "let @ = [2, 1] |> sort-by { |n| if n == 1 {", ["}; n } |> collect()"]), "where": ("j", "", "let @ = [1] |> where { |n| if n == 1 {", ["}; true } |> collect()"]),
 "par 1": ("j", "", "let @ = [1] |> par-map(jobs: 1) { |n| if n == 1 {", ["}; n } |> collect()"]), "par 2": ("j", "", "let @ = [1, 2] |> par-map(jobs: 2) { |n| if n == 1 {", ["}; n } |> collect()"]),
 "proc ?": ("p", "", "@p()?", []), "proc": ("p", "", "@p()", []), "proc value": ("p", "", "let @ = @p()", [R]), "proc list": ("i", "", "let _ = [@p()? for _ in [1, 2]]", []), "proc and": ("p", "", "let _ = true and [@p()?].len() == 1", []),
 "proc try": ("p", "", "let @: Result[Unit] = try { @p()? }", [R]), "proc int": ("i", "", "let @ = @p()?", ['print "got ${@}"']), "proc int value": ("i", "", "let @ = @p()", [R]), "proc plain": ("u", "", "@p()", []), "proc num": ("n", "", "let @ = @p()", ['print "num ${@}"']),
 "fn str": ("s", "", "let @ = @p()", ['print "str ${@}"']), "fn unit": ("v", "", "@p()", []), "fn list": ("w", "", "let @ = @p()", ['print "len ${@.len()}"']), "fn opt": ("o", "", "let @ = @p()", ['if @ is null { print "null" }']),
 "fn cond": ("q", "", 'if @p() { print "yes" }', []), "fn arg": ("s", "", "print $(@p())", []), "fn tail": ("n", "", "let @ = [@p(), 1]", []), "drop": ("p", "", "let _ = @p()", []), "drop int": ("i", "", "let _ = @p()", []), "else val": ("i", "", "let @ = @p() ?? 7", ['print "else ${@}"']),
 "guard": ("i", "", "let @ = match @p() { Ok(v) => v, Err(_) => 9 }", ['print "m ${@}"']), "in list": ("n", "", "let @ = [1, 2] |> map { |k| @p() + k } |> collect()", ['print "len ${@.len()}"']),
 "defer": ("d", "", "defer {", ["}"]), "errdefer": ("d", "", "errdefer {", ["}"]),
}
SIG = {"p": ("Result[Unit]", "Ok()", "Ok()"), "i": ("Result[Int]", "Ok(1)", "Ok(2)"), "u": (None, None, ""), "n": ("Int", "1", "2"), "s": ("Str", '"a"', '"b"'), "v": ("Unit", None, "let _ = 0"), "w": ("List[Int]", "[1]", "[2]"), "o": ("Int?", "1", "null"), "q": ("Bool", "true", "true")}
FAILS = {"run": "run false", "read": 'let _ = p"/nope".read_text()?', "fail": 'fail "m"', "fault": "let z@ = [1]; let _ = z@[7]", "exit 0": "exit 0", "exit 5": "exit 5", "proc": "bad()?", "proc defer": "bad2()?", "retry": "let q@ = retry [1ms] { run false } ?", "try": "let q@: Result[Unit] = try { run false }\nq@?", "within": "let q@ = within 9s { run false } ?", "Err": "let y@: Result[Unit] = bad()\ny@?", "stream": "for _ in broken() { let _ = 0 }"}
PRE = f'''proc bad() {EFF} -> Result[Unit] {{ run false; Ok() }}
proc bad2() {EFF} -> Result[Unit] {{ defer {{ run false }}; Ok() }}
stream made() {EFF} -> Stream[Int] {{ defer {{ print "made" }}; yield 1; yield 2 }}
stream broken() {EFF} -> Stream[Int] {{ defer {{ run false }}; yield 1 }}
'''
def make(rng):
    depth = rng.choice((1, 2, 2, 3, 3, 4)); names = list(S); procs = []; key = []
    focus = ["try", "try ?", "retry", "retry ?", "retry once", "retry first", "within", "within ?", "within bare", "proc ?", "for"]
    path = [rng.choice(focus) if rng.random() < .45 else rng.choice(names) for _ in range(depth)]
    base = rng.choice(("top", "main", "proc ?", "proc ?", "proc value", "proc int", "proc try"))
    if base.startswith("proc"): path = [base] + path
    hot = {rng.randrange(len(path)) for _ in range(rng.choice((1, 1, 1, 2, 3)))}
    key.append("top" if base != "main" else "main")
    def cleanup(i):
        k = rng.choice(list(FAILS)); f = FAILS[k].replace("@", f"c{i}")
        shape = rng.choice(("defer", "defer", "defer", "late", "err", "caught", "said"))
        key.append(f"<{shape} {k}>")
        if shape == "defer": return f'defer {{ print "d{i}"\n{f}\n print "no" }}'
        if shape == "said": return f'defer {{ print "s{i}" }}\ndefer {{ print "d{i}"\n{f} }}\ndefer {{ print "t{i}" }}'
        if shape == "err": return f'errdefer {{ print "e{i}"\n{f} }}'
        if shape == "caught": return f'defer {{ print "d{i}"\nlet v{i}: Result[Unit] = try {{ {f} }}\nif v{i} is Err(_) {{ print "caught" }} }}'
        return f'if true {{ let _ = 0 }}\ndefer {{ {f} }}'
    def body(i, fn, loop):
        if i == len(path):
            ways = ["end", "end", "run", "read", "fail", "exit 0", "exit 5", "fault", "proc", "proc defer", "stream"]
            if fn in SIG and fn != "d": ways += ["return"] * 6 + (["return err"] * 3 if fn in "pi" else [])
            if fn == "top": ways += ["return"] * 0
            if loop: ways += ["break"] * 4 + ["continue"] * 3
            w = rng.choice(ways); key.append("! " + w)
            if w == "end": return 'print "end"'
            if w == "return": return "return" if fn in "uv" else f"return {SIG[fn][1]}"
            if w == "return err": return 'return bad()' if fn == "p" and rng.random() < .5 else 'return Err(E.Bad(m: "x"))' if False else 'fail "x"'
            if w in ("break", "continue"): return w
            return FAILS[w].replace("@", "w")
        name = path[i]; kind, before, op, close = S[name]; n = f"x{i}"
        key.append(name)
        clean = cleanup(i) + "\n" if i in hot else ""
        nfn, nloop = (kind, False) if kind in "piunsvwoq" else ("d", False) if kind == "d" else (fn if kind != "j" else "j", False) if kind == "j" else (fn, loop or kind == "l")
        inner = body(i + 1, nfn, nloop)
        fmt = lambda t: t.replace("{n}", n).replace("{{", "{").replace("}}", "}") if "{n}" in t else t.replace("@", n)
        if kind in "piunsvwoq":
            ret, _, last = SIG[kind]
            procs.append(f"proc {n}p() {EFF} {'-> ' + ret + ' ' if ret else ''}{{\n{clean}{inner}\nprint \"p{i}\"\n{last}\n}}\n")
            lines = [fmt(op), *map(fmt, close)]
        else:
            lines = [x for x in (fmt(before), fmt(op), clean + inner, *map(fmt, close)) if x]
        return "\n".join(lines) + f'\nprint "a{i}"'
    text = body(0, "top" if base != "main" else "p", False)
    top = ""
    if rng.random() < .4: top = 'errdefer { print "ge" }\n'
    src = PRE + "".join(procs) + (f"proc main() {EFF} -> Result[Unit] {{\n{top}{text}\nOk()\n}}\n" if base == "main" else top + text + "\n")
    return " ".join(key), src
def one(b, src):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
        p = os.path.join(d, "s.xsh"); open(p, "w").write(src)
        try: r = subprocess.run([b, p], cwd=d, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30, errors="replace")
        except subprocess.TimeoutExpired: return "HANG", (), ""
        return r.returncode, tuple(r.stdout.split("\n")), r.stderr[:300]
def refused(r): return r[0] == 2 and not any(r[1]) and "err[" in r[2]
if __name__ == "__main__":
    seed, count, jobs, out, *bs = sys.argv[1:]; rng = random.Random(int(seed)); cs = {}
    while len(cs) < int(count):
        k, s = make(rng); cs.setdefault(s, k)
    c = collections.Counter(); why = collections.Counter()
    with cf.ThreadPoolExecutor(int(jobs)) as ex, open(out, "w") as o:
        def job(s):
            r = one(bs[0], s)
            return s, [r] + ([] if refused(r) else [one(b, s) for b in bs[1:]])
        for s, rs in ex.map(job, cs):
            if len(rs) == 1: c["Rust refuses"] += 1; why[rs[0][2].split("\n")[0][:110]] += 1; continue
            for b, z in zip(bs[1:], rs[1:]):
                a = rs[0]; t = os.path.basename(b)
                kind = "refused" if refused(z) else "same" if a[:2] == z[:2] else "WRONG 0" if z[0] == 0 != a[0] else "crash" if z[0] in (134, 70, -6, -11, "HANG") else "status" if a[0] != z[0] else "words"
                c[t, kind] += 1
                if kind not in ("same", "refused"): o.write(json.dumps([kind, t, cs[s], a, z, s]) + "\n")
    for k, v in sorted(c.items(), key=str): print(v, k)
    for k, v in why.most_common(12): print("   ", v, k)
