pure decode(value: Bytes) -> Result[Str] { value as Str }
print decode(b"a\xff")?
