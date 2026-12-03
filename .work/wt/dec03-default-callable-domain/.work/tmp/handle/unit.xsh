pure nop() -> Unit {}
pure choose(callback = nop) -> Pure { callback }
let callback = choose()
let ignored = callback.call()
print "ok"
