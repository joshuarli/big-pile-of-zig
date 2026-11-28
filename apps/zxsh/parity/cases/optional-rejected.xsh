var g: Int? = 1
proc reset() {
  g = null
}
let a: Int? = 3
let plus = a + 1
let shown = f"{a}"
let plain = 3 ?? 4
let wrong: Int = a
let fallback = a ?? b
let b: Int? = null
if g != null {
  reset()
  let after = g + 1
}
print $a
