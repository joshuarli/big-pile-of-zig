pure attempt(flag: Bool, value: Int) {
  if flag { return Err("stop") }
  Ok(value)
}
let result = attempt(true, 7)
match result { Err(problem) => print $problem.message; Ok(_) => print "unexpected" }
