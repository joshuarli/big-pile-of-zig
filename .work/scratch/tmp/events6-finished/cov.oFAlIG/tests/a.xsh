pure add(x: Int) -> Int { x + 1 }
test third { |_| assert add(3) == 4 }
test first { |_| assert add(4) == 5 }
test second { |_| assert add(2) == 3 }
