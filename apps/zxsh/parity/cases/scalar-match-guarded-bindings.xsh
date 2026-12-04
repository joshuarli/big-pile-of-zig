proc observe(value: Int) -> Bool {
  print $value
  value > 1
}
proc pick(value: Int) -> Int {
  match value {
    0 if observe(0) => 99,
    first if observe(first) => first + 10,
    second if second > 0 => second + 20,
    rest => rest,
  }
}
proc main() {
  assert pick(0) == 0
  assert pick(1) == 21
  assert pick(3) == 13
  match 7 { item => { print $item } }
}
