"""jz.py OUT REPS JOBS BUILD...: two jobs that end one after the other, each in its way, with or without a stop between."""
import itertools
import jx
EFF = "[process, error, io, time, fs]"
WAY = {"exit 0": "if n != \"z\" { exit 0 }", "exit 5": "if n != \"z\" { exit 5 }", "fails": "run ./f $n", "ends": "run ./n $n", "exit in its defer": "defer { exit 0 }; run ./n $n", "slow defer": "defer { time.sleep(250ms); note(n + \" deep\") }; exit 0",
       "fault": 'let q = [1]; let z = q[7]', "failing defer": "defer { run ./f $n }; exit 0"}
def cases():
    for (x, a), (y, b), first, waits, c, sig in itertools.product(WAY.items(), WAY.items(), ("a", "b"), ("time.sleep({}ms)", "run sleep 0.{}"), ("body", "defer", "try", "hook"), (None, "TERM", "hook")):
        if c == "hook" and sig: continue
        if sig and not {x, y} & {"exit 0", "exit in its defer", "slow defer"}: continue
        ta, tb = ("100", "260") if first == "a" else ("260", "100")
        m = f'let l = ["a", "b"] |> par-map(jobs: 2) {{ |n| if n == "a" {{ run ./m a; {waits.format(ta)}; {a} }} else {{ {waits.format(tb)}; {b} }}; n }} |> collect()'
        if c == "hook": src, st = f'on TERM {EFF} {{ {m}; note("hook ends") }}\ndefer {{ note("defer") }}\nrun ./w main\nnote("after")\n', ("TERM", ["main"])
        else: src, st = (f'on TERM {EFF} {{ note("hook") }}\n' if sig == "hook" else "") + jx.CTX[c].replace("MAP", m), ("TERM", ["a"]) if sig else None
        yield ("two", x + " / " + y, first + " first", "none", waits[:5] + " " + c, sig or "-"), src, jx.H, st
if __name__ == "__main__":
    src = open(jx.__file__).read().split('if __name__ == "__main__":')[1]
    jx.cases = cases
    import textwrap; exec(textwrap.dedent(src), jx.__dict__)
