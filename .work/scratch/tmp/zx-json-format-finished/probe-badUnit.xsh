proc config() -> Path { p"settings" }
proc show(value: Any) { print (codec.encode("json", value)?); Ok() }
proc plain() -> Unit { print "plain" }
cli main(path = config(), machine = false) [error, io] with { name: "sample" } {
  let result = try {
    if machine { show(true) } else { plain() }
  }
  if let Err(problem) = result { exit 2 }
  if machine { show(false) } else { print $path }
}
