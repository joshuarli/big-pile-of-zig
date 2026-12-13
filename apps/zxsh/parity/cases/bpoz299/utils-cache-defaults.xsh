pure label(value: Int = 7) -> Int { value }
proc count(value: Int = 15) -> Int { value }
print utils.cache(label).require(Int)?
print utils.cache(count).require(Int)?
