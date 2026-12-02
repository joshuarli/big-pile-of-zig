pure total(values) { values |> sum() }

let input = [8, 1, 8]
let values: Set[Int] = set.from(input)
let empty: Set[Int] = set.from([])
assert values == set.from([1, 8])
assert values != set.from([1, 9])
assert 8 in values
assert 9 not in values
assert (input |> sum()) == 17
assert (values |> sum()) == 9
assert (empty |> sum()) == 0
assert total(set.from([2, 2, 3, -1])) == 4
assert total(set.from([9223372036854775807, 1, -1])) == 9223372036854775807
