error TarError = Invalid
error Other = Broken | Lost

proc fail_with(which: Int) [error] -> Result[Int] {
  if which == 0 { return Err(TarError.Invalid("bad header")) }
  if which == 1 { return Err(Other.Broken("snapped")) }
  if which == 3 { return Err(Other.Lost("gone")) }
  Ok(which)
}

for which in [0, 1, 2, 3] {
  match fail_with(which) {
    Ok(value) => print f"ok {value}"
    Err(failure) => {
      match failure {
        TarError.Invalid {message} => print f"tar {message}"
        Other.Broken | Other.Lost => print f"other {failure.message}"
        else => print "else"
      }
      match failure {
        Other.Lost {message: m} => print f"lost {m}"
        else => print "not lost"
      }
      if let Other.Broken = failure { print "broken" } else { print "not broken" }
    }
  }
}
