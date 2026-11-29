type R = {a: Int}
proc f() [error] -> Result[R] {
  let x: Any = {a: "bad"}
  Ok(x.require(R)?)
}
let _ = f()?
