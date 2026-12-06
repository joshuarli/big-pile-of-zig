type O = {short: Bool}
proc bad() [error] -> Result[List[Int]] {
  error.fail("bad")?
  Ok([])
}
proc show(text: Str) [io] { print $text }
proc f(x: Result[List[Int]], o: O) [io, error] -> Unit {
  match x {
    Ok(values) => {
      if ! o.short { show("header") }
      for v in values { show(f"value {v}") }
    }
    Err(failure) => { show(failure.message); exit 9 }
  }
}
proc g(x: Result[List[Int]]) [io, error] -> Unit {
  match x {
    Ok(values) => {
      show("name")
      for v in values { show(if v > 1 { f"big {v}" } else { f"small {v}" }) }
    }
    Err(failure) => { show(failure.message); exit 1 }
  }
}
f(Ok([1, 2]), O(false))
f(Ok([3]), O(true))
g(Ok([1, 2]))
f(bad(), O(false))
