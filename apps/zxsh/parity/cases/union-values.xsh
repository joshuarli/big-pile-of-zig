# Unions of scalar members and `is` narrowing (SPEC 4.12, 5.4).
let a: Union[Int, Str, Bool] = 3
if a is Int {
  print ${a + 1}
} else if a is Str {
  print $a
} else {
  print ${a}
}
let word: Union[Str, Int] = "q"
if !(word is Str) {
  print ${word + 1}
} else {
  print $word
}
pure describe(x: Union[Int, Str]) -> Str {
  if x is Str {
    return x
  }
  f"int {x * 2}"
}
let swapped: Union[Int, Str] = word
print ${describe(1)} ${describe(swapped)}
let cells: List[Union[Int, Str]] = [1, "a", 2]
var ints = 0
for cell in cells {
  if cell is Int {
    ints += cell
  }
}
assert a == 3
assert word != "x"
print $ints
assert a is Str
