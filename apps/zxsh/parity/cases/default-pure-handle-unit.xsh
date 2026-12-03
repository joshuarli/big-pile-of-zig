pure nop() -> Unit {}
pure choose(callback = nop) -> Pure { callback }
let callback = choose()
print ${callback.call().require(Int)?}
