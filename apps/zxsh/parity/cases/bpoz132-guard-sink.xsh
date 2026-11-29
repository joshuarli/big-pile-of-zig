pure keep(flag) { guard flag else { return 0 }; 1 }
assert keep(true) == 1
assert keep(false) == 0
