pure change(value, unsigned: UInt, signed: Int) { var local = value; local = unsigned; local = signed; local }
pure reverse(value, unsigned: UInt, signed: Int) { var local = value; local = signed; local = unsigned; local }
assert change(null, 1, -1) == -1
assert reverse(null, 1, -1) == 1
let initial: UInt = 6
assert change(initial, 1, 4) == 4
