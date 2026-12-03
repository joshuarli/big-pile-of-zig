pure convert(value: Bytes) -> Result[Path] { value as Path }
let result = try { convert(b"a\0b")? }
assert result is Err(_)
print "caught"
