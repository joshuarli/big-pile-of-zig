error Problem = Bad(code: Int) : InvalidInput | Missing : NotFound
proc nested(outer: Bool) [error] -> Result[Result[Int, Problem]] {
  if outer { return Err(Problem.Missing()) }
  Ok(Err(Problem.Bad(code: 42)))
}
match nested(true) {
  Err(Problem.Missing) => print "outer"
  else => print "unexpected"
}
match nested(false) {
  Ok(inner) => {
    match inner {
      Err(.Bad {code}) => print $code
      else => print "unexpected"
    }
  }
  else => print "unexpected"
}
