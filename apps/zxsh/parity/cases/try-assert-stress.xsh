for i in range(1000) {
  let recovered: Result[Int] = try { assert false, f"bad {i}"; i }
  assert (recovered ?? i) == i
}
print "ok"
