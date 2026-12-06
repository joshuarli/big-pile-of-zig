# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:54: an if-let tail whose branches both leave the function.
proc pick(k: Int) [error] -> Int {
  if let Ok(x) = Ok(k) { return x } else { return 0 }
}
proc fails(k: Int) [error] -> Result[Int] {
  if let Ok(x) = Ok(k) { fail f"b{x}" } else { fail "a" }
}
print pick(1)
print (fails(1) is Err(_))
