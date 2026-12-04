proc enter() {
  env ({PATH: [p"/a", p"/b:c"]}) {
    print "body"
  }
}

proc count(value: Str) -> Int {
  env ({PATH: value}) {
    print "body"
  }?
  1
}

match enter() {
  Ok(_) => print "ok"
  Err(error) => print $error.message
}
let listed: Result[Unit] = try {
  env ({PATH: [p"/b:c"]}) {
    print "body"
  }?
}
match listed {
  Ok(_) => print "ok"
  Err(error) => {
    test.error_kind(Err(error), "env-value")?
    print $error.message
  }
}
let counted: Result[Int] = try {
  count("x\u{0}y")
}
match counted {
  Ok(_) => print "ok"
  Err(error) => {
    test.error_kind(Err(error), "nul-argv")?
    print $error.message
  }
}
count("x\u{0}y")
