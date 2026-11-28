proc check() -> Int {
  let text = "a\nb"
  assert text == "a\nc"
  3
}
print check()
