proc show(tag: Str) [env, error, io] {
  print $tag ${env.get_or("SCOPE_ONE", "unset")?}
}

proc enter(value: Str) [env, error, io] -> Result[Unit] {
  env ({SCOPE_ONE: "kept", SCOPE_TWO: value}) {
    show("body")
  }
}

let rejected: Result[Unit] = try {
  enter("x\u{0}y")?
}
match rejected {
  Ok(_) => print "ok"
  Err(error) => {
    test.error_kind(Err(error), "nul-argv")?
    print $error.message
  }
}
show("after")
enter("a=b")?
env ({SCOPE_ONE: "a", SCOPE_TWO: [p"/b:c"]}) {
  show("unreachable")
}?
