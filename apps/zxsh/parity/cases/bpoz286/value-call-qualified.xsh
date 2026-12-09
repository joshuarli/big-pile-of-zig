use words as src
let words = src.observed("a b c") |> src.parse_words(_)
print ${words.len()}
let more = "x y" |> src.parse_words()
print ${more.len()}
let joined = [b"a", b"b"] |> bytes.concat()
print ${joined.len()}
let s = "abc"
print ${"c" |> s.ends_with(_)}
print ${"c" |> s.ends_with()}
