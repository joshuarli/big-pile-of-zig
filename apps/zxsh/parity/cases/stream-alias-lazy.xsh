stream values(value) {
  let _ = time.now()
  print f"pulled:{value}"
  yield value
}
proc make() -> Result[Stream[Int]] {
  print "make ran"
  let create = values
  Ok(create(42))
}
let producer = make()?
print "created"
for item in producer {
  print $item
  break
}
