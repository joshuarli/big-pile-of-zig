pure identity(value: Int) -> Int { value }
pure other(value: Int) -> Str { f"other {value}" }
pure choose(callback = identity) -> Pure { callback }
let callback = choose(callback: other)
print ${callback.call(7).require(Str)?}
