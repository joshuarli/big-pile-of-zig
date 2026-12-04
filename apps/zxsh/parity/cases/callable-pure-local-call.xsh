pure increment(value: Int) -> Int { value + 1 }
let maybe: Pure? = increment
if let callback = maybe {
  let invalid = callback(41)
}
