let yes = (if true { 1 } else { 2 }) is Ok(_)
assert yes
match 1 {
  Ok(1) => print "yes"
  Ok(_) => print "no"
  Err(_) => print "err"
}
let empty: Map[Str, Any] = {}
let document = codec.decode("json", b"{}".utf8() ?? "") ?? empty
assert document.require(Map[Str, Any])? == empty
