  let ahead = rx"foo(?=bar)".find("foobar foobaz")
  assert ahead == [{start: 0, end: 3, text: "foo"}]
  assert rx"foo(?!bar)".find("foobar foobaz") == [{start: 7, end: 10, text: "foo"}]
  assert rx"(?<=é)x".replace("éxex éx", with: "-") == "é-ex é-"
  assert rx"(?<!é)x".replace("éxex éx", with: "-") == "éxe- éx"
