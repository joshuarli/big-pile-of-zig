pure identity(value) { value }
pure choose(value: Int = identity(2)) -> Int { value }
assert choose() == 2
pure invoke() -> Int { choose() }
assert invoke() == 2
