error Failure = Raised
pure consume(value: Error) -> Str { value.message }
pure fields_first(value) -> Str {
  let code = value.errno ?? 0
  let message = value.message
  let result = consume(value)
  f"{code}:{message}:{result}"
}
pure call_first(value) -> Str {
  let message = consume(value)
  let code = value.errno ?? 0
  f"{code}:{message}:{value.message}"
}
pure relay(value) { fields_first(value) }
assert fields_first(Failure.Raised("retained")) == "0:retained:retained"
assert call_first(Failure.Raised("retained")) == "0:retained:retained"
assert relay(Failure.Raised("retained")) == "0:retained:retained"
print "nominal error fields preserved"
