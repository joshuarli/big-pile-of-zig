pure increment(value: Int) -> Int { value + 1 }
pure decrement(value: Int) -> Int { value - 1 }
let selected = if true {
  let candidate = increment
  candidate
} else {
  let candidate = decrement
  candidate
}
let result = selected(3)
assert result == 4
print $result
