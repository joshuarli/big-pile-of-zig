proc show(values: List[Bool]) [io] {
  for v in values { print ${v} }
}
error E = Bad
let failure = try run.text false
let fine = try run.text true
proc untyped(n: Int) -> Result[Int] {
  if n == 0 { run false }
  if n == 1 { return Err(E.Bad("b")) }
  Ok(n)
}
show([failure is Err(_ is ProcessError), fine is Err(_ is ProcessError), untyped(0) is Err(_ is ProcessError), untyped(1) is Err(_ is ProcessError), untyped(2) is Err(_ is ProcessError)])
show([untyped(1) is Err(_ is E), untyped(0) is Err(_ is E), untyped(1) is Err(_ is Error)])
assert failure is Err(_ is ProcessError)
if let Err(e) = untyped(0) { print ${e is ProcessError} }
if let Err(e) = untyped(1) { print ${e is ProcessError} }
if let Err(e) = untyped(1) { print ${e is E} }
if let Err(e) = untyped(0) { print ${e is Error} }
if let Err(e) = failure { print ${e is ProcessError} }
