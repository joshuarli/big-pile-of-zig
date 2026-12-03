error Problem = Bad
pure choose(r: Result[Int, Problem]) -> Str {
  match r {
      Ok(value) => value
      Err(failure) => failure.message
    }
}
