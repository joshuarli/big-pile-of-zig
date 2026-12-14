for text in ["{", "", "[1,]", "1 2", "{\"key\":1,\"key\":2}", "9223372036854775808", "1e400", "null"] {
  if let Err(failure) = json.decode(text) { print $failure.message } else { print "ok" }
}
