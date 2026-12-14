proc g() -> Result[Unit] {
  let r: Result[Int] = Ok(1)
  match r { Ok(c) => fail "code"; Err(e) => fail "y" }
}
g()?
