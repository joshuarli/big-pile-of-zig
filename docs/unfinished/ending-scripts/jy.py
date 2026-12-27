"""jy.py OUT REPS JOBS BUILD...: sockets at the end of their block, and wider maps with an exit."""
import itertools
import jx
EFF = "[process, error, io, time, fs, net]"
HOOK = f'on TERM {EFF} {{ note("hook")@ }}\n'
def cases():
    ends = {"end": "", "fails": "run ./f a", "exit 0": "exit 0", "exit 5": "exit 5", "returns": "return Ok()", "stop": "run ./w a", "limit": "let q = within 200ms { run ./w a } ?", "defer fails": "defer { run ./f d }", "sleeps": "run ./m a; time.sleep(1s)"}
    outs = {"defer": 'defer { let c = peer(l); note(c) }\n'}
    for (e, end), hook in itertools.product(ends.items(), ("no", "hook", "exits")):
        if hook != "no" and e not in ("stop", "sleeps"): continue
        for kind in ("connection", "listener", "udp"):
            use = {"connection": 'let c = net.connect("127.0.0.1", l.port)?; defer { let n = c.send(b"bye"); if n is Err(_) { note("send fails") } else { note("sent") } }',
                   "listener": 'let m = net.listen("127.0.0.1", 0)?; defer { let c = net.connect("127.0.0.1", m.port, timeout: 1s); if c is Err(_) { note("closed") } else { note("open") }; m.close(); note("closes") }',
                   "udp": 'let u = net.udp_bind("127.0.0.1", 0)?; defer { note(f"{u.port > 0}"); let v = net.udp_bind("127.0.0.1", u.port); if v is Err(_) { note("bound") } else { note("free") } }'}[kind]
            look = 'defer { let p = l.accept(); if p is Ok(_) { let d = p?.recv(10); note(f"{(d?).len()}") } }\n' if kind == "connection" else ""
            for place in ("proc", "block", "deferred"):
                pre = {"no": "", "hook": HOOK.replace("@", ""), "exits": HOOK.replace("@", "; exit 6")}[hook] + f'proc work(l: TcpListener) {EFF} -> Result[Unit, Error] {{ {use}; errdefer {{ note("e") }}; {end or "note(\"works\")"}; Ok() }}\n' + 'let l = net.listen("127.0.0.1", 0)?\n' + look
                if place == "block" and e == "returns": continue
                body = {"proc": "work(l)?\nnote(\"after\")\n", "block": f"if l.port > 0 {{ {use}; errdefer {{ note(\"e\") }}; {end or 'note(\"works\")'} }}\nnote(\"after\")\n", "deferred": "defer { work(l)?; note(\"after\") }\nnote(\"body\")\n"}[place]
                yield ("socket", kind, e, "none", place, hook), pre + body, jx.H, ("TERM", ["a"]) if e in ("stop", "sleeps") else None
    # wider maps
    for jobs, leave, at, work in itertools.product((2, 3, 8), ("exit 0", "exit 5", "defer { exit 0 }; run ./f a", "run ./f a"), ("a", "c", "h"), ("run ./w $n", "time.sleep(1s)", 'let k = [1, 2] |> par-map(jobs: 2) { |q| run ./w $n; q } |> collect()')):
        if at != "a" and jobs == 2 and at == "h": continue
        first = 'run ./until b; ' if at == "a" and "sleep" not in work else "time.sleep(150ms); "
        quick = f'if n != "b" {{ run ./n $n }} else {{ {work} }}' if at != "a" else work
        code = f'let l = ["a", "b", "c", "d", "e", "f", "g", "h"] |> par-map(jobs: {jobs}) {{ |n| if n == "{at}" {{ {first}{leave} }} else {{ {quick} }}; n }} |> collect()'
        for c, ctx in (("body", jx.CTX["body"]), ("defer", jx.CTX["defer"])):
            yield ("wide", leave, f"{jobs} {at}", "none", c, work[:12]), jx.PRE + ctx.replace("MAP", code), jx.H, None
    for leave, where in itertools.product(("exit 0", "exit 5", "run ./f a", "for i in [1, 2] { if i == 2 { break } }"), ("inner", "hook", "within", "limit", "nested proc")):
        m = f'let l = ["a", "b"] |> par-map(jobs: 2) {{ |n| if n == "a" {{ run ./until b; {leave} }} else {{ run ./w b }}; n }} |> collect()'
        src, st = {"inner": (f'let o = ["x", "y"] |> par-map(jobs: 2) {{ |o| defer {{ note("item deep") }}; if o == "x" {{ {m}; note("x after") }} else {{ run ./w y }}; o }} |> collect()\nnote("after")\n', None),
              "hook": (f'on TERM {EFF} {{ {m}; note("hook ends") }}\ndefer {{ note("defer") }}\nrun ./w main\nnote("after")\n', ("TERM", ["main"])),
              "within": (f'let r = within 5s {{ {m}; note("in") }} ?\nnote("after")\n', None),
              "limit": (f'let r = within 600ms {{ {m}; note("in"); run ./w z }} ?\nnote("after")\n', None),
              "nested proc": (f'proc p() {EFF} {{ {m}; note("p after") }}\nlet o = ["x", "y"] |> par-map(jobs: 2) {{ |o| if o == "x" {{ p() }} else {{ run ./w y }}; o }} |> collect()\nnote("after")\n', None)}[where]
        yield ("inner", leave, where, "none", "-", "-"), 'defer { note("last") }\n' * (where != "hook") + src, jx.H, st
if __name__ == "__main__":
    src = open(jx.__file__).read().split('if __name__ == "__main__":')[1]
    jx.cases = cases
    import textwrap; exec(textwrap.dedent(src), jx.__dict__)
