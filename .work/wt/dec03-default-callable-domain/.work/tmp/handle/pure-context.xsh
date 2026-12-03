pure identity(value: Int) -> Int { value }
pure choose(callback = identity) -> Pure { callback }
pure apply(x: Int) -> Any { choose().call(x) }
print ${apply(7).require(Int)?}
