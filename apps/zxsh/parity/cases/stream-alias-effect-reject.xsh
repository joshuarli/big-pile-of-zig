stream values(value) {
  let _ = time.now()
  print f"pulled:{value}"
  yield value
}
proc denied() [] -> Result[Stream[Int]] {
  let create = values
  Ok(create(42))
}
