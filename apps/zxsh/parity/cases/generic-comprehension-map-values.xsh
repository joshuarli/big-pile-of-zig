pure by_key(value) { {key: value for key in ["z", "a"]} }
let numbers = by_key(7)
let words = by_key("row")
assert numbers.keys() == ["a", "z"]
assert numbers.values() == [7, 7]
assert words.values() == ["row", "row"]
let empty: Map[Int?] = {}
assert empty.values() == []
let ordered: Map[Int?] = {z: null, a: 2, m: 1}
let expected: List[Int?] = [2, 1, null]
assert ordered.values() == expected
