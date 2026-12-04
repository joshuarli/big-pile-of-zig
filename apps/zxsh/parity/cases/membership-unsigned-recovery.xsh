pure mutated(container) {
  var key = 1
  key -= 2
  try { key in container }
}

proc selected(container, key: Int) {
  key in container
}

pure declared(container: Map[UInt, Int], key: Int) -> Result[Bool] {
  Ok(key in container)
}

let unsigned: Map[UInt, Int] = {[0]: 7}
match mutated(unsigned) { Ok(_) => print "ok"; Err(e) => print $e.message }
match selected(unsigned, 0) { Ok(v) => print $v; Err(e) => print $e.message }
match selected(unsigned, -1) { Ok(v) => print $v; Err(e) => print $e.message }
match declared(unsigned, -1) { Ok(v) => print $v; Err(e) => print $e.message }
let attempted: Result[Unit] = retry [0ms] {
  print "attempt"
  let _ = 0 - 1 in unsigned
}
match attempted { Ok(_) => print "ok"; Err(e) => print $e.message }
