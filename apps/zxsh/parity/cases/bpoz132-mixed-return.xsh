pure mixed(flag: Bool) { if flag { return 1 } else { 2 } }
assert mixed(true) == 1
assert mixed(false) == 2
pure opposite(flag: Bool) { if flag { 2 } else { return 1 } }
assert opposite(true) == 2
assert opposite(false) == 1
