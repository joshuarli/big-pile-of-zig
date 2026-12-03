pure other(value: Int) -> Str { f"other {value}" }
pure choose(callback = other) -> Pure { callback }
let callback = choose()
print ${callback.call(7).require(Int)?}
