error PureReturnProblem = Stopped

pure pure_return_problem() -> Error {
  PureReturnProblem.Stopped()
}

pure pure_return_attempt(flag, value) {
  return Err(pure_return_problem()) when flag
  Ok(value)
}

pure pure_return_string(flag: Bool, value: Int) -> Result[Int, Str] {
  return Err("stop") when flag
  Ok(value)
}

let integer: Result[Int] = pure_return_attempt(false, 7)
let word: Result[Str] = pure_return_attempt(false, "kept")
assert integer == Ok(7)
assert word == Ok("kept")
assert pure_return_attempt(true, 7) is Err(_)
assert if let Err(problem) = pure_return_string(true, 7) { problem == "stop" } else { false }
