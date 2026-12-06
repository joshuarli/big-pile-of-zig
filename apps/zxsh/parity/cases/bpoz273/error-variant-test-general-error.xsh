error E = Missing(file: Str) | Bad
proc g() -> Result[Int] { Err(E.Bad("b")) }
match g() {
  Ok(_) => print "ok"
  Err(e) => print "${e is .Bad {..}}"
}
