pure fail(n: Int) -> Int { 1 / n }
pure choose(callback = fail) -> Pure { callback }
let callback = choose()
print ${callback.call(0).require(Int)?}
