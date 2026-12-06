let r: Result[Int] = Err(error("e"))
proc g() -> Result[Unit] { match r { Ok(c) => fail "code"; Err(e) => fail "y ${e.message}" } }
g()?
