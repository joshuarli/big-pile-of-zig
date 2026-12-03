pure sign(positive: Bool) -> Int {
  return 1 when positive
  -1
}
pure root(scratch: Bool) -> Path {
  return p"/tmp/scratch" when scratch
  p"/tmp/continuation"
}
let total = 1
  + 2
  * 3
let missing: Str? = null
let label = missing
  # a comment line does not end the expression
  ?? "fallback"
let bounded = total > 0
  and total < 10
let trimmed = " x "
  .trim()
print ${sign(false)} ${root(false).display()} $total $label ${bounded} $trimmed
