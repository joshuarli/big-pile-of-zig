"""ign.py OUT REPS JOBS BUILD...: both start with some signals ignored, as under `nohup`.

state: what a command sees (SigIgn, SigBlk) for each way to start one
kill:  a command that ends itself with a signal, for each way and place. It says "on" if it goes on
stop:  the script gets a signal while a command runs"""
import collections, concurrent.futures as cf, itertools, json, os, pathlib, re, signal, subprocess, sys, tempfile, time

EFF = "[process, error, io, time, fs]"

SIX = ["HUP", "INT", "QUIT", "TERM", "USR1", "USR2"]
ALL = "HUP INT QUIT TERM TSTP TTIN TTOU USR1 USR2 ALRM XCPU XFSZ WINCH VTALRM PROF".split()
IGNORED = {"none": [], "HUP": ["HUP"], "INT": ["INT"], "QUIT": ["QUIT"], "TERM": ["TERM"], "PIPE": ["PIPE"], "CHLD": ["CHLD"],
           "HUP+INT+QUIT": ["HUP", "INT", "QUIT"], "HUP+QUIT+TERM": ["HUP", "QUIT", "TERM"], "all": ALL, "all+PIPE": ALL + ["PIPE"]}
A = 'process.command_argv("./x", ["./x", "a"]'
# way: code. ./x is the command that is looked at, `never` comes if it is taken for good.
WAYS = {
    "run": "run ./x a",
    "run text": "let t = run.text ./x a ?",
    "run bytes": "let t = run.bytes ./x a ?",
    "run status": "let t = run.status ./x a; if t.signaled() { note(\"signaled\") } else { note(\"exited\") }",
    "run stream": "for l in run.stream --text ./x a { note(l) }",
    "run to a file": 'run ./x a > out.txt',
    "run with input": 'run ./x a < script.xsh',
    "pipeline, first": "run ./x a | run cat",
    "pipeline, last": "run echo 1 | run ./x a",
    "pipeline, middle": "run echo 1 | run ./x a | run cat",
    "pipeline text": "let t = run.text echo 1 | run ./x a ?",
    "spawn": "let c = spawn run ./x a ?; let r = wait c ?",
    "spawn, ignored result": "let c = spawn run ./x a ?; let r = wait c; if r is Err(_) { note(\"Err\") } else { note(\"Ok\") }",
    "within": "let r = within 10s { run ./x a } ?",
    "map 1": 'let l = ["a"] |> par-map(jobs: 1) { |n| run ./x $n; n } |> collect()',
    "map 2": 'let l = ["a", "b"] |> par-map(jobs: 2) { |n| run ./x $n; n } |> collect()',
    "retry": "retry [1ms] { run ./x a }",
    "try": "let r = try { run ./x a }; if r is Err(_) { note(\"Err\") } else { note(\"Ok\") }",
    "plan run": f"let s = process.run({A}))?; if s.signaled() {{ note(\"signaled\") }} else {{ note(\"exited\") }}",
    "plan": f"let c = spawn {A}) ?; let r = wait c ?",
    "plan same group": f"let s = process.run({A}, same_group: true))?",
    "plan time limit": f"let s = process.run({A}, timeout: 10s))?",
    "plan ignore_hup": f"let s = process.run({A}, ignore_hup: true))?",
    "plan spawn": f"let s = process.spawn({A}))?; time.sleep(300ms)",
    "plan spawn detach": f"let s = process.spawn({A}, detach: true))?; time.sleep(300ms)",
    "plan spawn session": f"let s = process.spawn({A}, new_session: true))?; time.sleep(300ms)",
    "plan spawn ignore_hup": f"let s = process.spawn({A}, ignore_hup: true))?; time.sleep(300ms)",
    "plan umask": f"let s = process.run({A}), umask: 0o22)?",
    "group": f"let g = unix.spawn_process_group({A}))?; time.sleep(300ms)",
    "group session": f"let g = unix.spawn_process_group({A}), new_session: true)?; time.sleep(300ms)",
    "group log": f'let g = unix.spawn_logged_process_group({A}), process.command_argv("./x", ["./x", "log"]))?; time.sleep(300ms)',
    "exec": f"unix.exec({A}))?",
    "exec env": f'let e: Map[Str] = {{PATH: "/usr/bin:/bin"}}; unix.exec_env({A}), e)?',
    "confined": f'let s = linux.run_confined({A}), read: [p"/"], write: [p"/"])?; if s.signaled() {{ note("signaled") }} else {{ note("exited") }}',
    "namespaces": f'let s = linux.run_in_namespaces({A}), unshare: ["uts"])?; if s.signaled() {{ note("signaled") }} else {{ note("exited") }}',
    "script ignores HUP": 'process.set_signal_action("HUP", "ignore")?; run ./x a',
    "script ignores TERM": 'process.set_signal_action("TERM", "ignore")?; run ./x a',
    "script default INT": 'process.set_signal_action("INT", "default")?; run ./x a',
}
PLACES = {
    "body": "WORK\nnote(\"never\")\n",
    "defer": 'defer { WORK; note("after") }\nnote("body")\n',
    "proc": f'proc f() {EFF} {{ defer {{ note("fd") }}; WORK; note("never") }}\nf()\nnote("end")\n',
    "exit 0 after": "WORK\nexit 0\n",
    "last": "WORK\n",
}
FEW = ["run", "run text", "run status", "run stream", "pipeline, first", "pipeline, last", "pipeline, middle", "spawn", "spawn, ignored result", "within", "map 1", "map 2", "retry", "try", "plan run", "plan", "plan same group", "plan time limit", "exec", "namespaces", "confined"]
STATE = 'grep "SigBlk\\|SigIgn" /proc/self/status | sed "s/^/$1 /" | tr "\\t\\n" "  " >state.$1'
HOOK = f'on SIG {EFF} {{ note("hook")@ }}\n'
STOPS = {
    "run": "run ./w a", "text": "let t = run.text ./w a ?", "status": "let t = run.status ./w a", "stream": "for l in run.stream --text ./w a { note(l) }",
    "pipe": "run ./w a | run ./w b", "spawn": "let c = spawn run ./w a ?; let r = wait c", "map 1": 'let l = ["a"] |> par-map(jobs: 1) { |n| run ./w $n; n } |> collect()',
    "map 2": 'let l = ["a", "b"] |> par-map(jobs: 2) { |n| run ./w $n; n } |> collect()', "plan run": 'let s = process.run(process.command_argv("./w", ["./w", "a"]))',
    "sleep": 'let _ = p"started.a".write("")?; time.sleep(5s)', "plain": "run ./p a", "plain text": "let t = run.text ./p a ?", "plain status": "let t = run.status ./p a",
}
STOP_PLACES = {
    "body": 'errdefer { note("errdefer") }\ndefer { note("defer") }\nWORK\nnote("never")\n',
    "hook": HOOK.replace("@", "") + 'errdefer { note("errdefer") }\ndefer { note("defer") }\nWORK\nnote("never")\n',
    "hook exits 5": HOOK.replace("@", "; exit 5") + 'defer { note("defer") }\nWORK\nnote("never")\n',
    "hook runs a command": HOOK.replace("@", '; run sh -c r"kill -SIG $$; echo on >words"; note("hook ends")') + 'defer { note("defer") }\nWORK\nnote("never")\n',
    "defer": 'defer { note("last") }\ndefer { WORK; note("after") }\n',
    "exit 0 in a defer": 'defer { exit 0 }\nWORK\nnote("never")\n',
}


def cases():
    for way, code in WAYS.items():
        for ign in IGNORED:
            yield ("state", way, "last", ign, "-"), code + "\n", {"x": STATE}, None
        for ign, blocked in itertools.product(("none", "HUP", "PIPE", "TERM"), ("TERM", "HUP,INT,USR1")):
            yield ("blocked", way, "last", ign, blocked), code + "\n", {"x": STATE}, None
    for way in FEW:
        for place, text in PLACES.items():
            for ign in ("none", "HUP", "INT", "QUIT", "TERM", "all"):
                for sig in ([ign] if ign in SIX else ["HUP", "TERM"]):
                    yield ("kill", way, place, ign, sig), text.replace("WORK", WAYS[way]), {"x": f"kill -{sig} $$; echo on >words; exit 0"}, None
    for (work, code), (place, text) in itertools.product(STOPS.items(), STOP_PLACES.items()):
        for ign, sig in (("none", "TERM"), ("HUP", "TERM"), ("INT", "TERM"), ("TERM", "INT"), ("QUIT", "INT"), ("HUP+INT+QUIT", "TERM"), ("HUP+QUIT+TERM", "INT"),
                         ("HUP", "HUP"), ("INT", "INT"), ("TERM", "TERM"), ("QUIT", "QUIT")):
            if sig in ("HUP", "QUIT") and "SIG" in text and place != "hook runs a command": pass
            yield ("stop", work, place, ign, sig), text.replace("WORK", code).replace("SIG", sig), {
                "w": "trap 'trap \"\" HUP INT QUIT TERM; echo \"$1 told\" >words; exit 1' HUP INT QUIT TERM\n: >started.$1\ni=0; while [ $i -lt 15 ]; do sleep 0.1; i=$((i+1)); done; echo \"$1 ends\" >words",
                "p": ": >started.$1\nexec sleep 1.5"}, (sig, ["a", "b"] if '"b"' in code or "w b" in code else ["a"])


MADE, STORE = {}, tempfile.TemporaryDirectory(prefix="ign-helpers")


def made(text):
    if text not in MADE:
        MADE[text] = pathlib.Path(STORE.name) / str(len(MADE))
        MADE[text].write_text("#!/bin/sh\n" + text + "\n"); MADE[text].chmod(0o755)
    return MADE[text]


def run(tool, key, source, helpers, stop):
    with tempfile.TemporaryDirectory(prefix="ign") as name:
        d = pathlib.Path(name)
        (d / "script.xsh").write_text('proc note(line: Str) [fs, error] { p"words".write(line + "\\n")? }\n' + source)
        for h, text in helpers.items():
            (d / h).symlink_to(made(text))  # written before anything runs: a copy still open in a starting process can't be run
        ign = IGNORED[key[3]]
        os.mkfifo(d / "words"); pipe = os.open(d / "words", os.O_RDWR | os.O_NONBLOCK | os.O_CLOEXEC)
        args = ["env", "--default-signal", *([f"--ignore-signal={','.join(ign)}"] if ign else []), *([f"--block-signal={key[4]}"] if key[0] == "blocked" else []), tool, "script.xsh"]
        with open(d / "err", "w") as err:
            p = subprocess.Popen(args, cwd=d, stdin=subprocess.DEVNULL, stdout=err, stderr=err, start_new_session=True, env={"PATH": "/usr/bin:/bin", "HOME": name})
        end = time.monotonic() + 15
        if stop:
            sig, who = stop
            while not all((d / f"started.{w}").exists() for w in who) and p.poll() is None and time.monotonic() < end: time.sleep(0.003)
            time.sleep(0.06)
            if p.poll() is None: os.kill(p.pid, getattr(signal, "SIG" + sig))
        while p.poll() is None and time.monotonic() < end: time.sleep(0.003)
        hang = p.poll() is None
        if hang: os.killpg(p.pid, 9); p.wait()
        time.sleep(0.02)
        try: words = os.read(pipe, 65536).decode().splitlines()
        except BlockingIOError: words = []
        os.close(pipe)
        words += sorted(re.sub(r"\s+", " ", f.read_text()).strip() for f in d.glob("state.*"))
        text = (d / "err").read_text(errors="replace")
        return ("HANG" if hang else p.returncode, tuple(words)), text


if __name__ == "__main__":
    out, reps, jobs, *builds = sys.argv[1:]
    todo = [(b, *c) for c in cases() for b in builds for _ in range(int(reps))]
    for t in todo:
        for text in t[3].values(): made(text)
    res = collections.defaultdict(list)
    with cf.ThreadPoolExecutor(int(jobs)) as pool:
        for t, r in zip(todo, pool.map(lambda t: run(*t), todo)): res[t[1], os.path.basename(t[0])].append(r)
    with open(out, "w") as f:
        for (key, b), rs in res.items():
            f.write(json.dumps([key, b, [[list(k), n] for k, n in collections.Counter(r[0] for r in rs).most_common()], rs[0][1][:300]]) + "\n")
    print(len(todo), "runs")
