type Details = {name: Str}
type Row = {value: Int, details: Details}
proc close() [io] { print "closed" }
stream rows() [io, error] -> Stream[Row] {
  defer close()
  yield {value: 2, details: {name: "two"}}
  print "unreached"
}
for {value, details: {name}} in rows() {
  print $value $name
  break
}
