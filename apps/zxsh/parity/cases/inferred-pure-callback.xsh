pure apply(callback, value) { callback(value) }
pure increment(value: Int) -> Int { value + 1 }
pure decorate(value: Str) -> Str { value + "!" }
let incremented = apply(increment, 41)
let decorated = apply(decorate, "demo")
assert incremented == 42
assert decorated == "demo!"
print $incremented
print $decorated
