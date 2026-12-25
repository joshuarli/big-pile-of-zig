"""How a failure moves up when no signal comes: where it starts, the function that it leaves and who called that.

Each script has three parts. A function `f` meets the failure, `g` calls it, and the script calls `g`. Both have a
`defer` and an `errdefer` that print. `right` gives XSH's status and words by the rules of section 11 of the document,
which come from XSH's description of `?` (docs/SPEC.md 8.3, 8.7, 9.3 and 13.4) and its source at the target."""
import itertools

EFFECTS = "[process, fs, error, io, time, env]"
HELPERS = f"""error E = Bad(m: Str)
proc bad() {EFFECTS} -> Result[Unit] {{ run false; Ok() }}
proc badi() {EFFECTS} -> Result[Int] {{ run false; Ok(1) }}
proc badb() {EFFECTS} -> Result[Bool] {{ run false; Ok(true) }}
proc closes() {EFFECTS} -> Result[Int] {{ defer {{ run false }}; Ok(1) }}
proc plain() {EFFECTS} -> Int {{ badi()? }}
pure pbadi() -> Result[Int] {{ fail "p" }}
pure pbadb() -> Result[Bool] {{ fail "p" }}
pure pplain() -> Int {{ pbadi()? }}
pure one() -> List[Int] {{ [1] }}
pure zero() -> Int {{ 0 }}
pure word() -> Str {{ "x" }}
pure same(n: Int) -> Int {{ n }}
pure none() -> Int? {{ null }}
stream broken() {EFFECTS} -> Stream[Int] {{ yield 1; let _ = badi()?; yield 2 }}
"""
# The five kinds of failure.
ERR = "err"        # met by the function itself: a `?`, a statement, a command, a pull from a stream
PASSED = "passed"  # one that a function below could not return, so that its call failed
CLEANUP = "cleanup"  # the first failure of a `defer`
FAULT = "fault"    # an index, a division: nothing catches it
EXITS = {"exit 0": 0, "exit 5": 5}

# Where a failure starts: a value of the type Int, or statements. {p} is "p" in a pure function.
VALUES = {
    "?": (ERR, "{p}badi()?"), "closes": (ERR, "closes()?"), "as": (ERR, "word() as Int"), "plain": (PASSED, "{p}plain()"), "fault": (FAULT, "one()[7]"), "divide": (FAULT, "1 / zero()"),
    "read": (ERR, 'p"/nope/x".read_text()?.lines().len()'), "text": (ERR, "(run.text false).lines().len()"),
}
STATEMENTS = {
    "bound ?": (ERR, "let r0 = {p}badi()\nlet _ = r0?"), "run": (ERR, "run false"), "run ?": (ERR, "run false ?"), "fail": (ERR, 'fail "m"'),
    "assert": (ERR, "assert zero() == 1"), "statement": (ERR, "bad()"), "condition": (ERR, "if {p}badb() { let _ = 0 }"),
    "exit 0": ("exit 0", "exit 0"), "exit 5": ("exit 5", "exit 5"),
    "stream for": (ERR, "for _ in broken() { let _ = 0 }"), "stream comprehension": (ERR, "let _ = [x for x in broken()]"),
    "stream collect": (ERR, "let _ = broken() |> collect()"), "stream count": (ERR, "let _ = broken() |> count()"),
    "callback": (ERR, "let _ = [1] |> map { |x| x + {p}badi()? } |> collect()"),
    "callback plain": (PASSED, "let _ = [1] |> map { |x| x + {p}plain() } |> collect()"),
    "callback fault": (FAULT, "let _ = [1] |> map { |x| x + one()[7] } |> collect()"),
    "job": (ERR, "let _ = [1, 2] |> par-map(jobs: 2) { |x| x + badi()? } |> collect()"),
    "job plain": (PASSED, "let _ = [1, 2] |> par-map(jobs: 2) { |x| x + plain() } |> collect()"),
    "job fault": (FAULT, "let _ = [1, 2] |> par-map(jobs: 2) { |x| x + one()[7] } |> collect()"),
    "one job": (ERR, "let _ = [1, 2] |> par-map(jobs: 1) { |x| x + badi()? } |> collect()"),
    "defer": (CLEANUP, "if true { defer { bad() } }"), "defer call": (CLEANUP, "if true { defer bad() }"), "defer ?": (CLEANUP, "if true { defer { let _ = badi()? } }"),
    "defer run": (CLEANUP, "if true { defer { run false } }"), "defer plain": (CLEANUP, "if true { defer { let _ = plain() } }"), "defer fault": (FAULT, "if true { defer { let _ = one()[7] } }"),
}
# Where a value stands. @ is the value.
PLACES = {
    "let": "let _ = @", "typed": "let n1: Int = @\nlet _ = n1", "argument": "let _ = same(@)", "print": "print ${@}", "text": 'print f"n {@}"', "command": "run true ${@}",
    "if": "if @ == 1 { let _ = 0 }", "else if": "if zero() == 1 { let _ = 0 } else if @ == 1 { let _ = 0 }", "while": "while @ == 1 { break }",
    "guard": "guard @ == 1 else { exit 9 }", "when": 'print "when" when @ == 1', "match": "match @ { 1 => { let _ = 0 }, else => { let _ = 0 } }",
    "arm": "let _ = match zero() { 0 => @, else => 2 }", "arm if": "let _ = match zero() { 0 if @ == 1 => 1, else => 2 }", "list": "let _ = [1, @]", "record": "let _ = {a: @}",
    "map": "let _ = {[word()]: @}", "record update": "let r1 = {a: 1}\nlet _ = {...r1, a: @}", "index": "let _ = one()[@]", "slice": "let _ = one()[0..@]", "operand": "let _ = 1 + @",
    "and": "let _ = zero() == 0 and @ == 1", "or": "let _ = zero() == 1 or @ == 1", "not": "let _ = ! (@ == 1)", "is": "let _ = @ is 1",
    "comprehension": "let _ = [x + @ for x in [1]]", "comprehension if": "let _ = [x for x in [1] if @ == 1]", "comprehension source": "let _ = [x for x in [@]]",
    "for": "for _ in [@] { let _ = 0 }", "range": "for _ in range(@) { let _ = 0 }", "loop body": "for _ in [1, 2] { let _ = @ }", "loop value": "let _ = loop { break @ }",
    "default": "let _ = with_default()", "fallback": "let _ = none() ?? @", "handler": "let _ = {p}badi() ?? { |failure| let _ = failure; @ }",
    "if value": "let _ = if zero() == 0 { @ } else { 1 }", "block value": "let _ = { @ }", "assign": "var n2 = 0\nn2 = @\nlet _ = n2", "add": "var n3 = 0\nn3 += @\nlet _ = n3",
    "cd": 'cd (p".") { let _ = @ }', "env": 'env ({A: "1"}) { let _ = @ }', "ctx": 'ctx "c" { let _ = @ }', "tempdir": "tempdir t1 { let _ = @ }",
    "with": 'with w1 = fs.open_root(p".")? { let _ = @ }', "within": 'let w2: Result[Unit] = within 9s { let _ = @ }\nif w2 is Err(_) { print "within" }', "within ?": "let _ = within 9s { @ } ?",
    "try": 'let t2: Result[Unit] = try { let _ = @ }\nif t2 is Err(_) { print "try" }', "try ?": "let _ = try { @ } ?",
    "retry": 'let t3: Result[Unit] = retry [1ms] { print "attempt"; let _ = @ }\nif t3 is Err(_) { print "retry" }', "retry ?": "let _ = retry [1ms] { @ } ?",
    "try defer": 'let t4: Result[Unit] = try { defer { let _ = @ } }\nif t4 is Err(_) { print "try" }',
    "retry defer": 'let t5: Result[Unit] = retry [1ms] { print "attempt"; defer { let _ = @ } }\nif t5 is Err(_) { print "retry" }',
    "assert if": "assert @ == 1", "assert message": 'assert zero() == 1, f"n {@}"',
    "map stage": "let _ = [1] |> map { |x| x + @ } |> collect()", "where": "let _ = [1] |> where { |x| x == @ } |> collect()", "sort-by": "let _ = [2, 1] |> sort-by { |x| x + @ } |> collect()",
    "flat-map": "let _ = [1] |> flat-map { |x| [x, @] } |> collect()", "each": "[1] |> each { |x| let _ = x + @ }", "tee": "let _ = [1] |> tee { |x| let _ = x + @ } |> collect()",
    "fold": "let _ = [1] |> fold(0) { |a, x| a + x + @ }", "reduce": "let _ = [1] |> reduce(@) { |a, x| a + x }", "any": "let _ = [1] |> any { |x| x == @ }", "all": "let _ = [1] |> all { |x| x == @ }",
    "group-by": "let _ = [1] |> group-by { |x| x + @ }", "unique-by": "let _ = [1] |> unique-by { |x| x + @ } |> collect()", "count": "let _ = [1] |> count { |x| x + @ }",
    "take": "let _ = [1] |> take(@) |> collect()", "defer": "if true { defer { let _ = @ } }", "errdefer": "if true { errdefer { let _ = @ }; run false }", "yield": "yield @",
}
# The function `f`: its kind, what it says that it returns, its last line and how `g` calls it.
FUNCTIONS = {
    "Int": ("proc", "-> Int", "1", "let _ = {}"), "List": ("proc", "-> List[Int]", "[1]", "let _ = {}"), "Unit": ("proc", "-> Unit", "let _ = 0", "{}"), "Int?": ("proc", "-> Int?", "1", "let _ = {}"),
    "Any": ("proc", "-> Any", "1", "let _ = {}"), "unsaid": ("proc", "", "let _ = 0", "{}"), "Result": ("proc", "-> Result[Unit]", "Ok()", "{}"), "Result[Int]": ("proc", "-> Result[Int]", "Ok(1)", "let _ = {}?"),
    "kept": ("proc", "-> Result[Int]", "Ok(1)", 'let k1 = {}\nif k1 is Err(_) {{ print "kept" }}'), "dropped": ("proc", "-> Result[Int]", "Ok(1)", "let _ = {}"),
    "own error": ("proc", "-> Result[Unit, E]", "Ok()", "{}"),
    "stream": ("stream", "-> Stream[Int]", "yield 1", "for _ in {} {{ let _ = 0 }}"),
    "pure Int": ("pure", "-> Int", "1", "let _ = {}"), "pure unsaid": ("pure", "", "1", "let _ = {}"), "pure Int?": ("pure", "-> Int?", "1", "let _ = {}"), "pure Result": ("pure", "-> Result[Int]", "Ok(1)", "let _ = {}?"),
}
# How `g` reaches it.
ROUTES = {
    "call": "", "alias": "", "module": "", "load": "", "comprehension": "let _ = [{} for _ in [1]]", "map": "let _ = [1] |> map {{ |x| {} }} |> collect()",
    "job": "let _ = [1, 2] |> par-map(jobs: 2) {{ |x| {} }} |> collect()", "one job": "let _ = [1, 2] |> par-map(jobs: 1) {{ |x| {} }} |> collect()",
    "defer": "defer {{ let _ = {} }}", "errdefer": "errdefer {{ let _ = {} }}\nrun false", "argument": "let _ = same({})", "condition": "if {} == 1 {{ let _ = 0 }}", "text": 'print f"n {{{}}}"',
}
# The function `g`.
CALLERS = {"Result": ("-> Result[Unit]", "Ok()"), "Result[Int]": ("-> Result[Int]", "Ok(1)"), "unsaid": ("", "let _ = 0"), "Int": ("-> Int", "1"), "Unit": ("-> Unit", "let _ = 0"), "Any": ("-> Any", "1"),
           "main": ("-> Result[Unit]", "Ok()"), "top": ("", "")}
# What the script does with `g`. The first is for one that returns a Result, the second for the others.
USES = {
    "statement": ("{g}", "let _ = {g}"), "kept": ('let r = {g}\nif r is Err(_) { print "err" }', ""), "dropped": ("let _ = {g}", ""), "is": ('if {g} is Err(_) { print "err" }', ""),
    "match": ('match {g} { Ok(_) => { print "ok" }, Err(_) => { print "err" } }', ""), "handler": ('let _ = {g} ?? { |failure| print "err"; let _ = failure; GOOD }', ""),
    "try": ('let r: Result[Unit] = try { let _ = {q} }\nif r is Err(_) { print "err" }', 'let r: Result[Unit] = try { let _ = {g} }\nif r is Err(_) { print "err" }'), "try dropped": ('let r: Result[Unit] = try { let _ = {g} }\nif r is Err(_) { print "err" }', ""),
    "retry": ('let r: Result[Unit] = retry [1ms] { print "attempt"; let _ = {q} }\nif r is Err(_) { print "err" }', 'let r: Result[Unit] = retry [1ms] { print "attempt"; let _ = {g} }\nif r is Err(_) { print "err" }'),
    "within": ('let r: Result[Unit] = within 9s { let _ = {q} }\nif r is Err(_) { print "err" }', 'let r: Result[Unit] = within 9s { let _ = {g} }\nif r is Err(_) { print "err" }'),
    "defer": ("defer { let _ = {q} }", "defer { let _ = {g} }"), "defer kept": ('defer { let r = {g}; if r is Err(_) { print "err" } }', ""),
    "callback": ('let r = [1] |> map { |x| {g} } |> collect()\nprint "len ${r.len()}"',) * 2, "job": ('let r = [1, 2] |> par-map(jobs: 2) { |x| {g} } |> collect()\nprint "len ${r.len()}"',) * 2,
}


def files(source, place="let", function="Int", route="call", caller="Result", use="kept"):
    """The script and its module, or None if the parts don't go together."""
    word, says, last, taken = FUNCTIONS[function]
    pure = word == "pure"
    effects = "" if pure else EFFECTS + " "
    texts, more = [], {}
    if pure and source not in ("?", "as", "plain", "fault", "divide", "bound ?", "fail", "assert", "condition", "callback", "callback plain", "callback fault"):
        return None
    if pure and place in ("print", "text", "try", "command", "guard", "when", "cd", "env", "tempdir", "with", "within", "within ?", "retry", "retry ?", "defer", "errdefer", "try defer", "retry defer"):
        return None
    if function == "own error" and (source not in ("plain", "fault", "divide", "run", "exit 0", "exit 5", "callback plain", "callback fault", "job plain", "job fault")
                                    and (not source.startswith("defer") or source == "defer ?") or route == "load"):
        return None  # an error of its own kind is all that it can return
    if source == "fail" and function not in ("Result", "Result[Int]", "unsaid", "kept", "dropped", "pure Result"):
        return None
    if route in ("argument", "condition", "text") and function not in ("Int", "Result[Int]", "pure Int", "pure unsaid", "pure Result"):
        return None
    if route == "load" and (word == "stream" or function == "Unit") or caller in ("Unit", "unsaid") and use in ("callback", "job"):
        return None
    if source in VALUES:
        value = VALUES[source][1]
        if source == "as" and place not in ("let", "typed", "assign", "block value"):
            value = f"({value})"
        inner = PLACES[place].replace("@", value)
        if place == "default":
            texts.append(f"{'pure' if pure else 'proc'} with_default(n: Int = {value}) {effects}-> Int {{ n }}\n")
    else:
        inner = STATEMENTS[source][1]
    if place == "yield" and word != "stream":
        return None
    body = f"{inner}\n{last}" if pure else f'defer {{ print "fd" }}\nerrdefer {{ print "fe" }}\n{inner}\nprint "f on"\n{last}'
    if route in ("module", "load"):
        says = says.replace("Int]", "Int, Error]").replace("Unit]", "Unit, Error]") if "Result" in says else says
    f = f"{word} f() {effects}{says} {{\n{body}\n}}\n"
    named = "f()"
    if route in ("module", "load"):
        named, head = "other.f()", "use other\n"
        more["other.xsh"] = "##! The other module.\n" + HELPERS + "".join(texts) + "## One of the script's functions.\nexport " + f
        if route == "load":
            if not says:
                return None
            head = f'type Loaded = module {{\n  export {word} f() {effects}{says}\n}}\nlet other = module.load(p"other.xsh")?.require(Loaded)?\n'
        texts = [head + HELPERS if route == "module" else HELPERS + head]
    else:
        texts = [HELPERS, *texts, f]
    if route == "alias":
        texts.append("let other = f\n")
        named = "other()"
    call = taken.format(named)
    if ROUTES[route]:
        if taken not in ("let _ = {}", "let _ = {}?"):
            return None
        named += "?" * taken.endswith("?")
        if route == "job" and named.endswith("?"):  # the second job could or could not have begun when the first one fails
            named = f"if x == 1 {{ {named} }}" + " else { 0 }" * ("Int" in says)
        call = ROUTES[route].format(named)
    text = "".join(texts).replace("{p}", "p" if pure else "")
    more = {name: other.replace("{p}", "p" if pure else "") for name, other in more.items()}
    says, last = CALLERS[caller]
    between = f'defer {{ print "gd" }}\nerrdefer {{ print "ge" }}\n{call.replace("{p}", "")}\nprint "g on"\n{last}\n'
    if caller == "main":
        return {"script.xsh": text + f"proc main() {EFFECTS} {says} {{\n{between}}}\n", **more}
    if caller == "top":
        return {"script.xsh": text + between, **more}
    end = USES[use][0 if says.startswith("-> Result") or not says else 1]
    if not end:
        return None
    if caller in ("unsaid", "Unit") or caller == "Result":
        end = end.replace("let _ = {q}", "{g}").replace("{q}", "{g}").replace("let _ = {g} }", "{g} }") if use not in ("dropped", "try dropped", "within") else end
        if use == "statement":
            end = "{g}"
    elif caller == "Result[Int]" and use == "statement":
        end = "let _ = {q}"
    end = end.replace("{q}", "g()?").replace("{g}", "g()").replace("GOOD", "2" if caller == "Result[Int]" else "let _ = 0")
    return {"script.xsh": text + f'proc g() {EFFECTS} {says} {{\n{between}}}\nerrdefer {{ print "te" }}\n{end}\nprint "end"\n', **more}


def keys():
    seen = set()
    for parts in ([(*VALUES, *STATEMENTS), ("let",), FUNCTIONS, ("call",), ("Result",), ("kept", "try", "try dropped")],
                  [("?", "closes", "plain", "fault"), PLACES, ("Int", "Result[Int]", "unsaid", "stream", "pure Int"), ("call",), ("Result",), ("kept",)],
                  [("?", "plain", "fault", "defer", "exit 5"), ("let",), FUNCTIONS, ROUTES, ("Result",), ("kept", "try")],
                  [("?", "plain", "fault", "defer", "defer plain", "exit 5"), ("let",), ("Int", "Result[Int]", "unsaid"), ("call",), CALLERS, USES]):
        for key in itertools.product(*parts):
            if key[4] in ("main", "top"):
                key = (*key[:5], "kept")
            if key not in seen and files(*key):
                seen.add(key)
                yield key


def start(source):
    """The kind of the failure there."""
    return (VALUES if source in VALUES else STATEMENTS)[source][0]


def leaves(kind, word, says):
    """What the caller meets when such a failure leaves the function: "value" is an `Err` that the function returns."""
    if kind in (None, FAULT, *EXITS):
        return kind
    returns = "Result" in says or word == "proc" and not says
    if not returns or kind == PASSED or kind == CLEANUP and ", E]" in says:
        return PASSED
    return "value"


def right(source, place="let", function="Int", route="call", caller="Result", use="kept"):
    """XSH's status and the words that it prints."""
    word, says, _, taken = FUNCTIONS[function]
    pure, words = word == "pure", []
    kind = start(source)
    # In `f`.
    caught = kind in (ERR, PASSED)
    if place.removesuffix(" defer") in ("try", "retry") and caught:
        words += ["try"] if "retry" not in place else ["attempt", "attempt", "retry"]
        kind = None
    elif place in ("retry", "retry defer"):
        words.append("attempt")
    elif place in ("try ?", "retry ?") and caught:
        kind = ERR
    elif place == "defer" and caught:
        kind = CLEANUP
    elif place == "errdefer":
        kind = ERR
    elif place == "default" and caught:
        kind = PASSED

    def end(name):
        return ([name + " on"] if kind is None else []) + ([name[0] + "e"] if kind not in (None, "exit 0") else []) + [name[0] + "d"]

    if not pure:
        words += end("f")
    if route == "job" and kind and leaves(kind, word, says) != "value":
        words = []  # the map drops what its jobs printed if it fails
    elif "job" in route and not taken.endswith("?") and leaves(kind, word, says) in (None, "value"):  # two calls
        words *= 2
    kind = leaves(kind, word, says)
    if word == "stream" and kind == PASSED:
        kind = ERR
    # In `g`.
    if kind == "value":
        if "kept" in taken and ROUTES[route] == "":
            words.append("kept")
            kind = None
        elif taken == "let _ = {}" and function == "dropped":
            kind = None
        else:
            kind = ERR
    if route == "defer":
        words.insert(0, "g on")
        kind = CLEANUP if kind in (ERR, PASSED) else kind
        words += ["ge"] * (kind not in (None, "exit 0")) + ["gd"]
    else:
        if route == "errdefer":
            kind = ERR  # the first failure counts, also before an `exit` in cleanup
        words += end("g")
    says = CALLERS[caller][0]
    if caller in ("main", "top"):
        return EXITS.get(kind, 3 if kind else 0), words
    kind = leaves(kind, "proc", says)
    # In the script.
    if use == "job":  # two calls, and the map drops what its jobs printed if it fails
        words = words * 2 if kind in (None, "value") else []
    if kind == "value" and use in ("kept", "dropped", "is", "match", "handler", "try dropped", "callback", "job", "defer kept"):
        words += {"dropped": [], "try dropped": [], "callback": ["len 1"], "job": ["len 2"]}.get(use, ["err"])
        kind = None
    elif use in ("try", "try dropped", "retry") and kind in ("value", PASSED):
        words = words + ["err"] if use != "retry" else ["attempt", *words, "attempt", *words, "err"]
        kind = None
    elif use == "retry":
        words = ["attempt", *words]
    if "defer" in use:
        return EXITS.get(kind, 3 if kind else 0), ["end", *words] + ["te"] * (kind not in (None, "exit 0"))
    words += ["end"] if kind is None else ["te"] * (kind != "exit 0")
    return EXITS.get(kind, 3 if kind else 0), words
