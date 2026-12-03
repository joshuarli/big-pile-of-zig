pure choose(callback = identity) -> Pure { callback }
pure identity(n: Int) -> Int { n }
let callback = choose()
print ${callback.call(7).require(Int)?}
