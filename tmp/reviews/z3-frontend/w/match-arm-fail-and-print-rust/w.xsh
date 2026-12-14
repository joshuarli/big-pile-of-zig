proc g() {
  let r: Result[Int] = Ok(1)
  match r { Ok(c) => print "ok"; Err(e) => fail "y" }
}
g()
