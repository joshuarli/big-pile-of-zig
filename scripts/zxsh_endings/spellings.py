"""Other ways to write the model's statements, which have to end a script just as well.

An event names one by its last word: `block cd` is a `cd` around the same body, `job 1 map` a `map` stage. {name} is the
statement's own name and {run} its command without the word `run`, {shell} only what the shell gets."""

# A scope's first line, and the lines after its body.
SCOPES = {
    "block": {
        "else": ('if false {{ print "no" }} else {{', ["}}"]),
        "match": ("match 1 {{ else => {{", ["}} }}"]),
        "if_let": ("if let 1 = 1 {{", ["}}"]),
        "cd": ('cd (p".") {{', ["}}"]),
        "env": ('env ({{A: "1"}}) {{', ["}}"]),
        "tempdir": ("tempdir {name} {{", ["}}"]),
        "with": ("with {name} = fs.open_root(p\".\")? {{", ["}}"]),
        "ctx": ('ctx "c" {{', ["}}"]),
        "if_value": ("let {name} = if true {{", ["  1", "}} else {{ 2 }}"]),
        "match_value": ("let {name} = match 1 {{ else => {{", ["  1", "}} }}"]),
        "cd_value": ('let {name} = cd (p".") {{', ["  1", "}}"]),
        "env_value": ('let {name} = env ({{A: "1"}}) {{', ["  1", "}}"]),
        "ctx_value": ('let {name} = ctx "c" {{', ["  1", "}}"]),
    },
    "for": {
        "range": ("for _ in range(1) {{", ["}}"]),
        "index": ("for {name}, _ in [1] {{", ["}}"]),
        "text": ('for _ in "a" {{', ["}}"]),
        "stage": ("for _ in [1] |> map {{ |n| n }} {{", ["}}"]),
        "queue": ("for _ in [1].to_queue() {{", ["}}"]),
    },
    "loop": {
        "while": ("while true {{", ["  break", "}}"]),
    },
    "lines": {"bytes": ('for _ in run.stream --bytes sh -c r"echo a; exec sleep 5" {{', ["  break", "}}"])},
    "try": {"value": ("let {name}: Result[Int] = try {{", ["  1", "}}"])},
    "job": {
        "bare": ("let {name} = [1] |> par-map(jobs: 2) {{ |n|", ["  n", "}} |> collect()"]),
        "map": ("let {name} = [1] |> map {{ |n| if n == 1 {{", ["}}; n }} |> collect()"]),
        "flat": ("let {name} = [1] |> flat-map {{ |n| if n == 1 {{", ["}}; [n] }} |> collect()"]),
        "tee": ("let {name} = [1] |> tee {{ |n| if n == 1 {{", ["}} }} |> collect()"]),
        "where": ("let {name} = [1] |> where {{ |n| if n == 1 {{", ["}}; true }} |> collect()"]),
        "sort": ("let {name} = [1] |> sort-by {{ |n| if n == 1 {{", ["}}; n }} |> collect()"]),
        "unique": ("let {name} = [1] |> unique-by {{ |n| if n == 1 {{", ["}}; n }} |> collect()"]),
        "group": ("let {name} = [1] |> group-by {{ |n| if n == 1 {{", ["}}; n }}"]),
        "count": ("let {name} = [1] |> count {{ |n| if n == 1 {{", ["}}; n }}"]),
        "any": ("let {name} = [1] |> any {{ |n| if n == 1 {{", ["}}; true }}"]),
        "fold": ("let {name} = [1] |> fold(0) {{ |a, n| if n == 1 {{", ["}}; a }}"]),
        "reduce": ("let {name} = [1] |> reduce(0) {{ |a, n| if n == 1 {{", ["}}; a }}"]),
        "each": ("[1] |> each {{ |n| if n == 1 {{", ["}} }}"]),
    },
}
# How a proc is called.
CALLS = {"module": "loaded.{name}()?",  # in a module that the script loads
         "statement": "{name}()", "let": "let _ = {name}()?", "comprehension": "let _ = [{name}()? for _ in [1]]",
         "list": "let _ = [{name}()?]", "record": "let _ = {{a: {name}()?}}",
         "both": "let _ = [1, 2].len() == 2 and [{name}()?].len() == 1"}
# Those whose block is an expression, as that of a `try` is.
VALUES = {"cd", "env", "tempdir", "ctx", "if_value", "match_value", "cd_value", "env_value", "ctx_value", "value"}


# Functions that a `call` calls. All but one do nothing that shows, and most procs have no `?` and give nothing back.
FUNCTIONS = {
    "outer": "proc outer() { unit(); unit() }",
    "unit": "proc unit() { let x = 1 }",
    "early": "proc early() { return }",
    "shown": "proc shown(text: Str) { print $text }",
    "number": "proc number() -> Int { 7 }",
    "maybe": "proc maybe() -> Result[Unit] { let x = 1; Ok() }",
    "failed": 'proc failed() -> Result[Int, E] { Err(E.Bad(m: "q")) }',
    "twice": "pure twice(n: Int) -> Int { n * 2 }",
    "same": "pure same(x) { x }",
}


def two(step):
    """A `let` with a second step, which runs after the pipeline gave its value, also when a signal ended that."""
    return ["let {name} = [(run {run} | run cat) is Ok(_), " + step + "]"]


# A statement's lines.
STATEMENTS = {
    "call": {"when": ["unit() when true"], "branch": ["if [1].len() == 1 {{ unit() }}"], "early": ["early()"],
             "outer": ["outer()"], "shown": ['shown("{name}")'], "value": ["let {name} = number()"],
             "drop": ["let _ = number()"], "result": ["maybe()?"], "err": ["let {name} = failed()"],
             "pure": ["let {name} = twice(2)"], "arg": ["let {name} = twice(number())"], "same": ["let _ = same(1)"],
             "let": ["let {name} = 1"], "var": ["var {name} = 1", "{name} += 1"], "text": ['let {name} = "a" + "b"'],
             "closure": ["let {name} = [1, 2] |> map {{ |n| n * 2 }} |> collect()"]},
    "piped": {"statement": ["run {run} | run cat"]},
    "run": {"plan": ['let {name}p = process.command_argv("sh", ["sh", "-c", {shell}])',
                     "let {name} = process.run({name}p)?"],
            "errors_to_file": ['run {run} 2> p"{name}"']},
    "text": {"bytes": ["let {name} = run.bytes {run}"], "unused": ["run.text {run}"],
             "capture": ["let {name} = run.capture --text {run} ?"]},
    "if_err": {"status": ["run.status {run} | run cat"], "assert": ["assert (run {run} | run cat) is Err(_) or true"],
               "while": ["while (run {run} | run cat) is Err(_) and false {{ }}"],
               "match": ["match run {run} | run cat {{", "  Ok(_) => {{}}", "  Err(_) => {{}}", "}}"],
               # These second steps look at signals, those under "pipe" don't.
               "first": two('([1, 2] |> first()) is Ok(_)'),
               "stage": two('([1, 2] |> map {{ |n| n }} |> count()) == 2'),
               "attempt": two('try {{ 1 }} is Ok(_)'),
               "branch": two('(if args.len() == 0 {{ 1 }} else {{ 2 }}) == 1'),
               "limit": two('within 1s {{ 1 }} is Ok(_)'),
               "when": ['print "never" when (run {run} | run cat) is Err(_) and false']},
    "status": {"run": ["let {name} = run {run}"],
               "plan": ['let {name}p = process.command_argv("sh", ["sh", "-c", {shell}])',
                        "let {name} = process.run({name}p)"]},
    "hold": {"any": ["let {name}h = spawn run sleep 0.3?", "{late}", "let {name} = process.wait_any([{name}h])"],
             "ready": ["let {name}h = spawn run sleep 0.3?", "{late}", "let {name} = process.wait_ready([{name}h])"],
             "cancel": ['let {name}h = spawn run sh -c r"trap true TERM; sleep 1; sleep 0.25"?', "run sleep 0.05", "{late}",
                        'let {name} = {name}h.cancel(signal: "TERM", kill_after: 900ms)'],
             "read": ["run mkfifo {name}", 'run sh -c r"sleep 0.3 >{name} 2>/dev/null &"', "{late}",
                      'let {name} = p"{name}".read_text()']},
    "pipe": {"record": ["let {name} = {{a: run {run} | run cat}}"],
             "status": ["let {name} = run.status {run} | run cat"],
             "length": two('[1].len() == 1'),
             "comprehension": two('[n for n in [1, 2]].len() == 2'),
             "join": two('(["a"] |> join(",")) == "a"'),
             "write": two('p"{name}".write("x") is Ok(_)')},
    "wait": {"list": ["let {name}h = spawn run {run}?", "let {name} = wait [{name}h]"]},
    "ask": {"wait": ["let {name}h = spawn run {run}?", "let {name} = wait {name}h ?"]},
    "fail": {"assert": ["assert 1 == 2"], "convert": ['let _ = "x" as Int'], "run": ["run false"],
             "text": ["let _ = run.text false"], "missing": ["run /nope/x"], "piped": ["run false | run cat"]},
    "fault": {"index": ["let _ = [1][5]"], "overflow": ["let _ = 9223372036854775807 + [1].len()"]},
    "sleep": {"poll": ["{late}", 'let {name} = unix.poll_fds([{{fd: 0, events: ["readable"]}}], {number}ms)',
                       'print "{name}"']},
    "accept": {"recv": ['let {name}l = net.listen("127.0.0.1", 0)?',
                        'let {name}c = net.connect("127.0.0.1", {name}l.port)?', "{late}",
                        "let {name} = {name}c.recv(max_bytes: 5, timeout: {number}ms)", 'print "{name}"']},
    "stdin": {"text": ["{late}", "let {name} = io.stdin_text()", 'print "{name}"'],
              "bytes": ["{late}", "let {name} = io.stdin_read(5)", 'print "{name}"']},
    "exit": {"when": ["exit {number} when true"], "call": ["if [1].len() == 1 {{ exit {number} }}"]},
    "return": {"when": ["return Ok() when true"]},
}
