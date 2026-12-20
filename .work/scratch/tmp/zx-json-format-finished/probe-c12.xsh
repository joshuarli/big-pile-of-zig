proc emit(value: Any) { print (codec.encode("json", value)?); Ok() }
cli main(machine = false) [error, io] with { name: "sample" } {
  let result = try {
    if machine { emit(true) } else { print "normal" }
  }
  if let Err(problem) = result { exit 2 }
  Ok()
}
