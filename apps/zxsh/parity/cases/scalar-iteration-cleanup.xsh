proc pick() [] -> Int {
  for character in "ab" {
    defer { print $character }
    return 7 when character == "b"
  }
  0
}
stream characters() [] -> Stream[Str] {
  for character in "é🙂" {
    defer { print f"cleanup:{character}" }
    yield character
  }
}
print ${pick()}
for character in characters() { print $character; break }
