pure replace(result: Result[Int], other: Result[Int]) -> Bool {
  var current = result
  match other {
    Ok(value) => { current = Ok(value) }
    Err(failure) => { current = Err(failure) }
  }
  current is Ok(_)
}
let ok: Result[Int] = Ok(1)
let failed: Result[Int] = Err(error.failure("bad"))
assert !replace(ok, failed)
assert replace(failed, ok)
