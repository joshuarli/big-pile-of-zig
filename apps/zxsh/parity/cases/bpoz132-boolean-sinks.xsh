pure looping(flag) { while flag { return 1 }; 0 }
pure negate(flag) { !flag }
pure both(left, right) { left and right }
pure either(left, right) { left or right }
assert looping(true) == 1
assert looping(false) == 0
assert negate(false)
assert both(true, true)
assert either(false, true)
