enum Color: Str {
  Red = "red",
  Green = "green",
}
let y: Any = "purple"
let c = y.require(Color)?
print ${c == Red}
