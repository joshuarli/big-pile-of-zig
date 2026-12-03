pure check_item(value: Int) -> Int { assert value != 0, "bad"; value }
var out: List[Int] = []
let r: Result[List[Int]] = try {
  out += [7]
  out += [check_item(item) for item in [1, 0]]
  out
}
assert r is Err(_)
assert out == [7]
