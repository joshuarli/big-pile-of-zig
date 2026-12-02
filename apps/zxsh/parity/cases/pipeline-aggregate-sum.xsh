pure sum_int(values: List[Int]) -> Int { values |> sum() }
assert sum_int([1, -4, 10]) == 7
assert sum_int([]) == 0

pure sum_list(values) { values |> sum() }
pure sum_one(value) { [value] |> sum() }
assert sum_list([7, -2]) == 5
assert sum_one(-9) == -9
