# Parentheses around an `if` expression that starts a statement are kept:
# without them the statement reads as an `if` statement, which has no value.
# core/lib/gnu_grep.xsh writes this form in a branch of an `if` expression.
proc pick(flag: Bool, n: Int) -> Int {
  let x = if flag { (if n > 2 { 10 } else { 20 }) } else { 30 }
  x
}

proc tail(n: Int) -> Int {
  (if n > 0 { n * 2 } else { 0 - n })
}

print (pick(true, 1))
print (pick(true, 5))
print (pick(false, 5))
print (tail(4))
print (tail(-3))
