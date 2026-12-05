type Pair = proc(left: Int, right: Int) [io] -> Int
proc mark(label: Str, value: Int) [io] -> Int { print $label; return value }
proc add(left: Int, right: Int) [io] -> Int { print "call:body"; return left + right }
let typed: Pair = add
let erased: Proc = typed
print ${erased.call(mark("first", 7), mark("second", 8))?.require(Int)?}
