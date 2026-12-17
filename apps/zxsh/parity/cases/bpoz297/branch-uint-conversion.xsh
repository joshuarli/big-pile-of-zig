pure choose(v: Int, y: Bool) -> UInt {
  if y { v } else { 0 }
}

pure divide(a: UInt, b: UInt, y: Bool) -> UInt {
  if y { a / b } else { a }
}

proc main() {
  let a: UInt = 10
  let b: UInt = 3
  let x: UInt = if true { a / b } else { 0 }
  let v: Int = 7
  let y: UInt = if true { v } else { 0 }
  print f"{choose(5, true)} {divide(10, 3, true)} {x} {y}"
}
