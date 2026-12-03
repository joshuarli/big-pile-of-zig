pure identity(value: Int = 8) -> Int { value }
pure choose(callback = identity) -> Pure { callback }
print ${choose().call().require(Int)?}
