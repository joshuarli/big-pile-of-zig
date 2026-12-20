pure helper(s: Int) -> Int { s + 1 }
test z { |_| assert helper(1) == 2 }
test a { |_| assert helper(3) == 4 }
