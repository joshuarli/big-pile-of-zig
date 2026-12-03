var calls = 0
proc next() [] -> Int {
  calls += 1
  -1
}
pure label(n: Int) -> Str {
  match n {
    -1 => "negative"
    0 => "zero"
    else => "other"
  }
}
pure code(n: Int) -> Int {
  return match n { -1 => 3, else => 4 }
}
error LabelError = Bad
pure wrapped(n: Int) -> Result[Int, LabelError] {
  return match n { 0 => 8, else => 9 }
}
let picked: Str = match next() {
  1 => "one"
  -1 => "first negative"
  -1 => "second negative"
  else => "other"
}
assert picked == "first negative"
assert calls == 1
assert label(-1) == "negative"
assert label(0) == "zero"
assert label(2) == "other"
assert code(-1) == 3
assert code(2) == 4
assert wrapped(0)? == 8
assert wrapped(2)? == 9
let boolean = match false { true => 1, false => 2 }
assert boolean == 2
match calls { 1 => print "one call" }
