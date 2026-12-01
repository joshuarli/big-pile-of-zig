let rows = [{key: "a", detail: {value: 2}}, {key: "b", detail: {value: 3}}]
for {key, detail: {value: n}} in rows {
  print $key $n
}
for {key: _} in rows {
  print "row"
}
let key = "outer"
var next = rows
for {key, ..} in next {
  next = [{key: "replacement", detail: {value: 0}}]
  if key == "a" { continue }
  print $key
}
print $key
