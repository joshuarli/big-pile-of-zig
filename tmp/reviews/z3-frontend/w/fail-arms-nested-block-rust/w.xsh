proc g() -> Result[Unit] {
  let r: Result[Int] = Ok(1)
  match r {
    Ok(s) => { match s { 1 => fail "one"; _ => fail "other" } }
    Err(e) => fail "y"
  }
}
g()?
