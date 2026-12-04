error Failure = Missing(code: Int)
let ok: Result[Int, Failure] = Ok(3)
let first: Map[Result[Int, Failure]] = {}
let values = first.set("alpha", ok).set("beta", Err(.Missing(code: 9)))
for entry in values {
  match entry.value {
    Ok(value) => print $value
    Err(.Missing {code: observed}) => print $observed
  }
}
