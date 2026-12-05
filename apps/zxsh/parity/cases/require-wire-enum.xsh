enum Color: Str {
  Red = "red",
  Green = "green",
}
pure parse(value: Str) -> Result[Color] {
  if let Ok(c) = value.require(Color) {
    Ok(c)
  } else {
    Err(error.failure(f"unknown color '{value}'"))
  }
}
let a = parse("red")
if let Ok(c) = a { print ${c == Red} ${c == Green} }
if let Err(e) = parse("blue") { print ${e.message} }
let r = "green".require(Color)
if let Ok(c) = r { print ${c == Green} }
let x: Any = 3
let r2 = x.require(Color)
if let Err(e) = r2 { print ${e.message} }
let r3 = "Red".require(Color)
if let Err(e) = r3 { print ${e.message} }
let y: Any = "red"
let r4 = y.require(Color)
if let Ok(c) = r4 { print ${c == Red} }
enum Plain {
  A,
  B,
}
let plain: Any = "A"
if let Err(e) = plain.require(Plain) { print ${e.message} }
