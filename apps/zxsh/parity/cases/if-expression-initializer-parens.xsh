# Parentheses around an `if` expression that initializes a binding change
# nothing, so they stay an error even though a statement may begin with them.
proc pick(n: Int) -> Int {
  let x = (if n > 2 { 10 } else { 20 })
  x
}

print (pick(1))
