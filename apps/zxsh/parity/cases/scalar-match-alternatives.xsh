pure choose(value: Int) -> Str {
  match value {
    1 | 2 => "small"
    3 | 4 => "large"
    else => "other"
  }
}
assert choose(1) == "small"
assert choose(2) == "small"
assert choose(3) == "large"
assert choose(4) == "large"
assert choose(5) == "other"
let all = [1, 2] |> fold(0) { |acc, number|
  match number { 1 | _ => { let result = acc + number; result } }
}
assert all == 3
let boolean = match true { true | false => 7 }
assert boolean == 7
let fallback = match 2 { 1 | _ => 3, 2 => 4 }
assert fallback == 3
var observed = 0
match 4 {
  1 | 4 => { observed = 9 }
  else => { observed = 7 }
}
assert observed == 9
