pure replace(value, replacement) { var local = value; local = replacement; local }
let newly_optional = replace(null, [2])
assert newly_optional == [2]
let typed: Int? = 4
let typed_list: List[Int]? = [1]
let replaced: List[Int] = replace([1], [2])
let from_null: List[Int]? = replace(null, [2])
let optional_from_null: List[Int]? = replace(null, typed_list)
let absent: List[Int]? = replace(typed_list, null)
let n: Int? = replace(typed, null)
assert replace(null, null) == null
assert replaced == [2]
assert from_null == [2]
assert optional_from_null == [1]
assert absent == null and n == null
let initial: Map[Str, Int] = {one: 1}
let next: Map[Str, Int] = {two: 2}
let mapped: Map[Str, Int] = replace(initial, next)
assert mapped == next
let first_set = set.from([1])
let second_set = set.from([2])
let placed = replace(first_set, second_set)
assert placed == second_set
type Item = {name: Str}
let optional: Item? = {name: "kept"}
assert replace(null, optional) == {name: "kept"}
assert replace(optional, null) == null
