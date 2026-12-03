pure two(a: Int, b: Int = if true { let n = 7; n } else { 0 }) -> Int { a * b }
pure choose(callback = two) -> Pure { callback }
let callback = choose()
print ${callback.call(5).require(Int)?}
