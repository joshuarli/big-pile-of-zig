let a: Union[Int, Str] = 3
let shown = f"{a}"
let plus = a + 1
let narrow: Int = a
let twice: Union[Int, Int] = 1
let single: Union[Int] = 1
let wrong: Union[Int, Str] = true
let plain = 3
if plain is Int {
  print "x"
}
if a is Bool {
  print "y"
}
print ${a}
