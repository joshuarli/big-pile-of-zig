test test_percent_decode_preserves_url_and_form_semantics {
  assert "".percent_decode()? == ""
  assert "plain/é+".percent_decode()? == "plain/é+"
  assert "x+caf%C3%a9%2B%2f%00".percent_decode(plus_as_space: true)? == "x café+/\0"
  assert "x+%2B".percent_decode(plus_as_space: false)? == "x++"
  assert "%25%32%46".percent_decode()? == "%2F"
  assert "%q1%%41%é%2".percent_decode()? == "%q1%A%é%2"
  let wrapped = "prefix%41suffix"
  assert wrapped[6..9].percent_decode()? == "A"
  test.error_kind("%ff".percent_decode(), "invalid-utf8")
  test.error_kind("%c3".percent_decode(), "invalid-utf8")
}
