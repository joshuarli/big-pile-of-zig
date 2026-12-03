const zero = 0.0
const negative_zero = -0.0
const nan = 0.0 / 0.0
const same_zero = [[zero, 2.0], [3.0]] == [[negative_zero, 2.0], [3.0]]
const different_length = [[zero], [3.0]] != [[zero]]
const different_element = [[zero, 2.0]] != [[zero, 3.0]]
const nan_unequal = [[nan]] != [[nan]]
assert same_zero
assert different_length
assert different_element
assert nan_unequal
