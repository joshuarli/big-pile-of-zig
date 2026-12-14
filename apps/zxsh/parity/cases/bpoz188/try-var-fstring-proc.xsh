proc main() [io] {
  let r = try {
    var label = "none"
    if true { label = "set" }
    f"label={label}"
  }
  print f"{r ?? "x"}"
}
