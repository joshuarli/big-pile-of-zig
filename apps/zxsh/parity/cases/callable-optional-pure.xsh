pure increment(value: Int) -> Int { value + 1 }
let maybe: Pure? = increment
var result = 0
if let callback = maybe {
  result = callback.call(41).require(Int)?
}
print $result
