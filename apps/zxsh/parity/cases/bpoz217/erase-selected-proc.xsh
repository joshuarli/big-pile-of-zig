type Callback = proc(value: Int) [io] -> Int
proc increment(value: Int) [io] -> Int { print "increment"; return value + 1 }
proc decrement(value: Int) [io] -> Int { print "decrement"; return value - 1 }
let typed: Callback = if args.len() == 0 { increment } else { decrement }
let erased: Proc = typed
print ${typed(4)} ${erased.call(7)?.require(Int)?}
