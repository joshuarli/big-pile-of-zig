type Parsed = {value: Int, issue: Str?, warning: Bytes?}

pure parse_tail(value: Int) -> Parsed {
  if value < 0 { {value: 0, issue: "negative", warning: null} } else if value > 0 { {value: value, issue: "positive", warning: null} } else { {value: value, issue: null, warning: null} }
}
for value in [-1, 3, 0] {
  let result = parse_tail(value)
  print (result.value) (result.issue ?? "clear") (result.warning == null)
}
