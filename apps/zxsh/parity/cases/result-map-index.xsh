var calls = 0
proc key() -> Str { calls += 1; "all" }
proc values(ok: Bool) [error] -> Result[Map[Str, Int]] {
  fail "bad" when !ok
  ["all"] |> reduce-by(sum: true) { |key| {key, value: 15} }
}
proc read(ok: Bool) [error] -> Result[Int] { values(ok)?[key()] }
assert read(true)? == 15
assert calls == 1
if let Err(failure) = read(false) { assert failure.message == "bad" } else { assert false }
assert calls == 1
proc checked_key(ok: Bool) [error] -> Result[Str] {
  fail "key failure" when !ok
  "all"
}
proc checked(ok: Bool) [error] -> Result[Int] { values(true)?[checked_key(ok)?] }
assert checked(true)? == 15
if let Err(failure) = checked(false) { assert failure.message == "key failure" } else { assert false }
