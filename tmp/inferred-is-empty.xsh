pure empty(value) -> Bool { value.is_empty() }
assert empty("")
assert !empty("a")
assert empty(b"")
assert !empty(b"a")
let empty_list: List[Int] = []
assert empty(empty_list)
assert !empty([1])
let empty_map: Map[Str, Int] = {}
assert empty(empty_map)
let values: Map[Str, Int] = {a: 1}
assert !empty(values)
let empty_set: Set[Int] = set.empty()
assert empty(empty_set)
assert !empty(set.from([1]))
