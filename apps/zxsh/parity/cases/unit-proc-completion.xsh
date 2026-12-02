proc quiet(flag: Bool, value: Str) [process, error] {
  if flag {} else { print $value }
}
proc settle(outcome: Result[Int, Str]) [process, error] {
  match outcome {
    Ok(_) => {}
    Err(failure) => { print f"failed: {failure}" }
  }
}
let good: Result[Int, Str] = Ok(1)
let bad: Result[Int, Str] = Err("bad")
quiet(true, "skipped")?
quiet(false, "shown")?
settle(good)?
settle(bad)?
let handled: Result[Unit] = quiet(true, "also skipped")
assert handled == Ok()
proc generic(outcome) {
  match outcome {
    Ok(item) => { print f"ok: {item}" }
    Err(failure) => { print f"failed: {failure}" }
  }
}
generic(good)?
generic(bad)?
let different: Result[Str, Str] = Ok("different")
generic(different)?
proc choose(flag: Bool) [] { if flag { "yes" } else { "no" } }
print ${choose(true)?} ${choose(false)?}
