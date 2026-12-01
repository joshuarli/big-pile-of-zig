let m: Map[Int] = {["x"]: 1}
let absent = m.get("missing")
match absent {
  Err(_) => print "missing"
  Ok(value) => print $value
}
let present = m.get("x")
match present {
  Ok(value) => print $value
  Err(_) => print "wrong"
}
