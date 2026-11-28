# Optional values and the facts null tests prove (SPEC 4.6, 5.4, 8.4).
const owner: Str? = null
let a: Int? = null
let b: Int? = 4
print ${a ?? 7} ${b ?? 7} ${owner ?? "nobody"} ${a ?? b ?? 9}
if b != null {
  print ${b + 1}
}
if a == null and b != null {
  print "narrowed" ${b * 2}
}
if a == null or a < 3 {
  print "small"
} else {
  print ${a * 2}
}
if !(b == null) {
  print ${b - 1}
}
pure bump(x: Int?) -> Int? {
  if x == null {
    return null
  }
  x + 1
}
print ${bump(1) ?? 0} ${bump(null) ?? 0}
let cells: List[Int?] = [1, null, 3]
var total = 0
for cell in cells {
  if cell != null {
    total += cell
  }
}
print $total ${cells[1] ?? -1}
var c: Str? = null
c = "set"
guard c != null else {
  exit 1
}
print f"{c}!"
let d = if a == null { 0 } else { a }
assert b == 4
assert 4 == b
print $d
