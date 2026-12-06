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
error F = Worse
let n = 3
proc typed() -> Result[Int, E] { Err(E.Bad("b")) }
show([fine is Ok(_ is Str), untyped(2) is Ok(_ is Int), failure is Err(e is ProcessError), failure is Err(_ is E), failure is Err(_ is Int)])
let a = n is ProcessError
if let Err(e) = typed() { let b = e is F }
if let Err(e) = failure { let c = e is E }
