error TarError = Invalid
error Other = Broken | Lost

proc fail_with(which: Int) [error] -> Result[Int] {
  if which == 0 { return Err(TarError.Invalid("bad header")) }
  if which == 1 { return Err(Other.Broken("snapped")) }
  Ok(which)
}

proc describe(which: Int) [error] {
  match fail_with(which) {
    Ok(value) => print f"ok {value}"
    Err(failure) => {
      if let TarError.Invalid {message} = failure {
        print f"invalid: {message}"
      } else {
        print f"other: {failure.message}"
      }
    }
  }
  print "described"
}

describe(0)
describe(1)
describe(2)
let direct = TarError.Invalid("direct")
if let TarError.Invalid {message} = direct {
  print f"direct: {message}"
}
if let TarError.Invalid {message: text} = direct {
  print f"renamed: {text}"
} else {
  print "unreachable"
}
