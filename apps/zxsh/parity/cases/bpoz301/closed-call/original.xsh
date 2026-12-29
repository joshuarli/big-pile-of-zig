pure double(v: Int) -> Int { v * 2 }
pure scale(v: Int, by: Int) -> Int { v * by }
pure go(tag) {
  let bump: pure(v: Int) -> Int = double
  let scaled: pure(v: Int, by: Int) -> Int = scale
  f"{tag}{bump(1)}{scaled(by: 5, v: 3)}"
}
pure half(v: UInt) -> Int { v / 2 }
pure halved(tag, v: Int) {
  let part: pure(v: UInt) -> Int = half
  let _ = tag
  part(v) + part(4)
}
print ${go("a")} ${halved(1, 6)}
