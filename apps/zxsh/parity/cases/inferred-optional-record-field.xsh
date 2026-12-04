type Options = {output: Str?, tries: Int}
pure number(text: Str) -> Int { text.byte_len() }
pure make(value) -> Options {
  let options: Options = {output: value, tries: 1}
  {...options, tries: number(value)}
}
pure box(value) -> Options { let options: Options = {output: value, tries: 1}; options }
assert make("xyz").tries == 3
assert make("xyz").output == "xyz"
assert box(null).output == null
assert box("yes").output == "yes"
