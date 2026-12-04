error Failure = Missing(source: Str) : NotFound | Gone : NotFound | Other
pure label(value: Failure) -> Str {
  match value {
    is NotFound => "missing",
    Failure.Other => "other",
  }
}
pure belongs(value: Failure) -> Bool { value is NotFound }
let missing: Failure = .Missing(source: "file")
let other: Failure = .Other()
let gone: Failure = .Gone("gone")
assert missing is NotFound
assert belongs(missing)
assert !belongs(other)
assert gone is NotFound
assert !(other is NotFound)
assert label(missing) == "missing"
assert label(gone) == "missing"
assert label(other) == "other"
print "ok"
