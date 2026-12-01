let values: List[List[Int]] = [later()]
pure later() { [1] }
assert values[0][0] == 1
