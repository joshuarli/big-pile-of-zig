var out: List[Int] = []
let result: Result[List[Int]] = try {
  out += [7]
  assert false, "stopped"
  out += [8]
  out
}
assert result is Err(_)
assert out == [7]
