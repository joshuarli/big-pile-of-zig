stream values(value: Int) [time] -> Stream[Int] {
  let _ = time.now()
  print f"pulled:{value}"
  yield value
}
proc make() [time] -> Result[Stream[Int]] {
  Ok(values(42))
}
let producer = make()?
print "created"
for item in producer {
  print $item
  break
}
