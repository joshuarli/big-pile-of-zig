error Trouble = Bad(text: Str)
proc work() [io] -> Result[Int, Trouble] {
  defer { print "cleanup" }
  let result: Result[Int] = try { assert false, "caught"; 3 }
  let value = result ?? 7
  return Err(Trouble.Bad(f"value {value}"))
}
match work() {
  Ok(value) => print $value
  Err(Trouble.Bad {text}) => print $text
}
