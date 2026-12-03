pure identity(value: Int) -> Int { value }
proc other(value: Int) [io] -> Int { print "effect"; value }
pure choose(callback = identity) -> Pure { callback }
let callback = choose(other)
print ${callback.call(7).require(Int)?}
