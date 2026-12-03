proc show(value: Bytes) {
  let result = try { value as Str }
  match result { Ok(text) => print $text; Err(error) => print $error.message }
}
show(b"abc")?
show(b"a\xff")?
show(b"a\xc3")?
show(b"a\xc0\x80")?
show(b"a\xed\xa0\x80")?
show(b"a\xf4\x90\x80\x80")?
