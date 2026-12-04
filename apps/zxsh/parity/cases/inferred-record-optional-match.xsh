type Options = {output: Str?, tries: Int}
pure number(text: Str) -> Int { text.byte_len() }
pure apply(options, key: Str, value) -> Options {
  match key {
    "o" => {...options, output: value}
    "t" => {...options, tries: number(value)}
    else => options
  }
}
pure annotated(options: Options, key: Str, value: Str) -> Options {
  match key {
    "o" => {...options, output: value}
    "t" => {...options, tries: number(value)}
    else => options
  }
}
let base: Options = {output: null, tries: 1}
var first = apply(base, "o", "x")
assert first.output == "x"
first.output = null
assert base.output == null
assert apply(base, "t", "xyz").tries == 3
assert apply(base, "t", "xyz").output == null
assert annotated(base, "o", "x").output == "x"
