pure length(values) { values.len() }
pure length_declared(values: List[Int]) -> Int { values.len() }
let values: NonEmpty[Int] = [1, 2]
assert length(values) == 2
assert length_declared(values) == 2
let copy: NonEmpty[Int] = values
assert copy[0] == 1
pure bytes_count(value: Bytes) -> Int { value.len() }
pure first_size(values) { bytes_count(values[0]) }
let byte_values: NonEmpty[Bytes] = [b"one"]
assert first_size(byte_values) == 3
var changed: NonEmpty[Int] = [4]
changed = [5, 6]
changed[0] = 7
assert changed[0] == 7
type Many = NonEmpty[Int]
let aliased: Many = changed
assert aliased[0] == 7
let made: Many = [3]
assert length(made) == 1
pure validated(values: NonEmpty[Int]) -> Int { values.len() }
let inferred = values
assert validated(inferred) == 2
assert validated([9]) == 1
let joined: NonEmpty[Int] = values + []
assert joined.len() == 2
let grown: NonEmpty[Int] = values.push(3)
assert grown.len() == 3
assert values == [1, 2]
assert [1, 2] == values
let maybe: List[Int]? = values
assert maybe != null
