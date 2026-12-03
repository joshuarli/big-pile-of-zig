pure decode(value) -> Result[Str] { value as Str }
pure part(value) -> Result[Str] { value[0..1] as Str }
assert decode(b"hello")? == "hello"
assert part(b"hello")? == "h"
assert decode(b"\xc3\xa9")? == "é"
pure bounded(value) -> Result[Str] { value[-4..99] as Str }
assert bounded(b"hello")? == "ello"
assert bounded(b"hi")? == "hi"
let nul = decode(b"a\x00b")?
assert nul.byte_len() == 3
assert decode(b"")? == ""
