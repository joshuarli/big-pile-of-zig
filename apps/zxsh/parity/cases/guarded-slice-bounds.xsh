proc bound() [error] -> Int {
  print bound
  1
}
let missing: Bytes? = null
let present: Bytes? = b"abcd"
assert (missing?[bound()..bound()] ?? b"empty") == b"empty"
assert present?[bound()..3] == b"bc"
let numbers: List[Int]? = [3, 5, 7]
assert numbers?[..2] == [3, 5]
let word: Str? = "aéb"
assert word?[1..2] == "é"
