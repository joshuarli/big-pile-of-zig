assert rx"foo(?=bar)".find("foobar foobaz") == [{start: 0, end: 3, text: "foo"}]
assert rx"foo(?!bar)".find("foobar foobaz") == [{start: 7, end: 10, text: "foo"}]
assert rx"(?<=é)x".replace("éxex éx", with: "-") == "é-ex é-"
assert rx"(?<!é)x".replace("éxex éx", with: "-") == "éxe- éx"
let flag = regex.compile(r"(?<!\S)--prerelease\b")?
assert flag.matches("gh --prerelease")
assert ! flag.matches("gh--prerelease")
assert flag.find("--prerelease")[0].start == 0
assert rx"^([^:=#\s][^:=#]*?)\s*(::?)(?!=)(.*)$".captures("a: b") == ["a: b", "a", ":", " b"]
assert regex.compile(r"(?<=a+)b") is Err(_)
assert regex.compile(r"(?<!a|bc)d") is Err(_)
assert regex.compile(r"(a\1)") is Err(_)
