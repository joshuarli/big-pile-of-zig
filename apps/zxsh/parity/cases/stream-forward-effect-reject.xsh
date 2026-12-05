stream values(value) {
  let _ = time.now()
  print f"pulled:{value}"
  yield value
}
proc make() -> Result[Stream[Int]] {
  let create = values
  Ok(create(42))
}
proc denied() [] -> Result[Stream[Int]] { make() }
