pure inc(value: Int) -> Int { value + 1 }
proc main() {
  let value = 2
  assert inc(value: value) == 3
}
