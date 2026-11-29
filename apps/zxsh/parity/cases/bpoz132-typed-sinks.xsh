pure as_int(value) { let out: Int = value; out }
pure return_int(value) -> Int { value }
pure in_list(value) { [value, 1] }
assert as_int(42) == 42
assert return_int(7) == 7
assert in_list(4) == [4, 1]
pure want(value: Int) -> Int { value }
pure forward(value) { want(value) }
assert forward(8) == 8
