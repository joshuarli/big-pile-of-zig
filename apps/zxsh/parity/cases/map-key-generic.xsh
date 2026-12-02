pure keys(entries) {
  entries.keys()
}
let strings: Map[Str, Int] = {z: 8, a: 1, m: 3}
assert keys(strings) == ["a", "m", "z"]
let ints: Map[Int, Bool] = {[7]: true, [-2]: false}
assert keys(ints) == [-2, 7]
let empty: Map[Str, Bytes] = {}
assert keys(empty).len() == 0
