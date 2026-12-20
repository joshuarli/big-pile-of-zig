pure decode(value: Str) -> Result[Str, Error] { value.percent_decode() }
assert decode("a+b")? == "a+b"
assert "x+%2b%2F%00".percent_decode(plus_as_space: true)? == "x +/\0"
assert "x+%2b".percent_decode(false)? == "x++"
assert "%25%32%46".percent_decode()? == "%2F"
assert "%+a%-0%_0%2%q%%41%é%".percent_decode()? == "%+a%-0%_0%2%q%A%é%"
assert "%c3%A9".percent_decode()? == "é"
test.error_kind("%c3".percent_decode(), "invalid-utf8")?
match "é%41%FF".percent_decode() {
  Ok(_) => assert false
  Err(e) => assert e.message == "percent-decoded data is not valid UTF-8 at byte 3"
}
