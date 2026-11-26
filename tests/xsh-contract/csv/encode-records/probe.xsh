let rows = [{a: "one", b: "two"}, {a: "three", b: "four"}]
print csv.encode(rows, columns: ["b", "a"])?
print csv.encode(rows, headers: false, columns: ["b", "a"])?
let reordered = [{a: "one", b: "two"}, {b: "four", a: "three"}]
print csv.encode(reordered)?
print csv.encode(reordered, headers: false)?
match csv.encode([{a: "one", b: "two"}, {a: "three"}]) {
  Err(CodecError.UnsupportedValue {..}) => print "missing-column"
  else => print "other"
}
match csv.encode([{a: "one", b: "two", c: "three"}], columns: ["a", "b"]) {
  Err(CodecError.UnsupportedValue {..}) => print "extra-column"
  else => print "other"
}
match csv.encode(rows, columns: ["a", "a"]) {
  Err(CodecError.Options {..}) => print "duplicate-columns"
  else => print "other"
}
