error Problem = Bad(id: Int)
proc error_value() [error] {
  Err(Problem.Bad(id: 5), cause: Problem.Bad(id: 6))
}
let err: Result[Unit] = try { Err(Problem.Bad(id: 7), cause: Problem.Bad(id: 8))? }
match error_value() {
  Err(Problem.Bad {id: id}) => print (id)
  Ok(_) => print "unexpected"
}
match err {
  Err(Problem.Bad {id: id}) => print (id)
  Ok(_) => print "unexpected"
}
