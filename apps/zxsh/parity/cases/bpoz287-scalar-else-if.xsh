for input in [1, 2, 3] {
  if let 1 = input {
    print one
  } else if let 2 = input {
    print two
  } else {
    print other
  }
}

let input = 2
let selected = if let 1 = input { "one" } else if let 2 = input { "two" } else { "other" }
assert selected == "two"
