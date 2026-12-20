proc catalog_file() -> Path { p"a" }
pure render(v: Bool) -> Str { "normal" }
proc emit(value: Any) { print (codec.encode("json", value)?); Ok(Ok()) }
cli main discover(catalog = catalog_file(), machine = false) [error, io] with { name: "sample" } {
  if machine { emit(true) } else { print render(true) }
}
