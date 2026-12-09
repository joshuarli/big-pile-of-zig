pure add(left: Int, right: Int) -> Int { left + right }
let value = add(1 / 0, "not-an-int".parse_int()?)
print $value
