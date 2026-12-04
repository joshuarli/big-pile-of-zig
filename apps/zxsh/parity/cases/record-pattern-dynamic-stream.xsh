proc close() [io] { print "closed" }
stream rows() [io, error] -> Stream[Record] {
  defer close()
  yield {value: 2, details: {name: "two"}}
  print "unreached"
}
for {value, ..} in rows() { print $value }
