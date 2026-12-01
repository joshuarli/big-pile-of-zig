let absent: Str? = null
let known = {answer: 42, maybe: absent}
let erased: Record = known
let key = "may" + "be"
assert key in known
assert key in erased
assert "missing" not in known
assert "missing" not in erased
assert "answer" in known
assert "answer" in erased
