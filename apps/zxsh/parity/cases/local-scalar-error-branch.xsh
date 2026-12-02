proc local(flag) {
  let outcome = if flag { Ok(1) } else { Err("declined") }
  print "unreachable"
}
local(true)?
