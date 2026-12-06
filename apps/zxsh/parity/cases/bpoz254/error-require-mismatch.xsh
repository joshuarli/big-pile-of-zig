let failure = try run.text false
if let Err(process_error) = failure {
  print ${process_error.require(Int) is Err(_)}
  if let Err(m) = process_error.require(List[Str]) { print $m.message }
  if let Err(m) = process_error.require(Str) { print $m.message }
}
error E = Bad(code: Int)
let typed: Result[Int, E] = Err(.Bad(code: 1))
if let Err(bad) = typed {
  if let Err(m) = bad.require(Str) { print $m.message }
}
