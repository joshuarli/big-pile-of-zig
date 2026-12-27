"""jr.py OUT REPS JOBS BUILD...: every way to leave an attempt of `retry`, with a cleanup on the way that fails, stops or works."""
import itertools
import jx
EFF = "[process, error, io, time, fs]"
LEAVE = {"return": "return Ok()", "return Err": 'fail "m"', "break": "break", "continue": "continue", "exit 0": "exit 0", "exit 5": "exit 5", "fails": "run ./f a", "read": 'let _ = p"none".read_text()?', "ends": "run ./n ends", "proc": "q()?"}
CLEAN = {"fails": "defer { run ./f d }", "reads": 'defer { run ./n d; let _ = p"none".read_text()? }', "works": "defer { run ./n d }", "exits": "defer { exit 0 }", "errdefer fails": "errdefer { run ./f e }", "waits": "defer { run ./m r; run ./s d }", "two": "defer { run ./f d2 }; defer { run ./n d1 }", "none": ""}
WHERE = {"block": "if n == 1 { if true { CLEAN; LEAVE }; run ./n never }", "attempt": "CLEANIF; if n == 1 { LEAVE }", "try in it": "if n == 1 { let t: Result[Unit] = try { CLEAN; LEAVE }; run ./n after-try }", "within": "if n == 1 { let t = within 5s { CLEAN; LEAVE } ?; run ./n after-within }"}
CTX = {"proc": "p()?\n", "try": "let r = try { p()? }\nnote(\"after try\")\n", "defer": 'defer { p()?; note("after p") }\nnote("body")\n', "value": 'let r = p()\nif r is Err(_) { note("Err") } else { note("Ok") }\n', "errdefer": 'errdefer { p()? }\nrun ./f x\n'}
def cases():
    for (l, leave), (c, clean), (w, where), (x, ctx) in itertools.product(LEAVE.items(), CLEAN.items(), WHERE.items(), CTX.items()):
        if l in ("break", "continue") and w == "within": continue
        for sig in ((None, "TERM", "hook") if c == "waits" and w in ("block", "attempt") else (None,)):
            body = where.replace("CLEANIF", clean.replace("{ ", "{ if n == 1 { ", 1).replace(" }", " } }", 1) if clean and c != "two" else clean).replace("CLEAN", clean or "let _ = 0").replace("LEAVE", leave)
            inner = f'n += 1; run ./n try; {body}; run ./n went'
            loop = f'let r: Result[Unit] = retry [1ms] {{ {inner} }}; if r is Err(_) {{ note("retry Err") }}; note("on")'
            src = (f'on TERM {EFF} {{ note("hook") }}\n' if sig == "hook" else "") + f'proc q() {EFF} -> Result[Unit] {{ defer {{ run ./n qd }}; run ./f q; Ok() }}\nproc p() {EFF} -> Result[Unit] {{ var n = 0; errdefer {{ note("p e") }}; for i in [1, 2] {{ {loop} }}; note("p ends"); Ok() }}\n' + 'errdefer { note("errdefer") }\ndefer { note("defer") }\n' + ctx + 'note("end")\n'
            yield ("leave", l, c, "none", w + " / " + x, sig or "-"), src, jx.H, ("TERM", ["r"]) if sig else None
if __name__ == "__main__":
    src = open(jx.__file__).read().split('if __name__ == "__main__":')[1]
    jx.cases = cases
    import textwrap; exec(textwrap.dedent(src), jx.__dict__)
