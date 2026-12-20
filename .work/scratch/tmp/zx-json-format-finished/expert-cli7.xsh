proc write_out() -> Result[Unit] { print "normal" }
proc catalog_file() -> Path { p"a" }
proc emit(value: Any) { print (codec.encode("json", value)?); Ok() }
cli main(catalog = catalog_file(), machine = false) [error, io] with { name: "sample" } {
  let result = try {
    if machine { emit(true) } else { write_out() }
  }
  if let Err(problem) = result { exit 2 }
  Ok()
}
