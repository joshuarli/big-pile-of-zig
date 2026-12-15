for format in ["%8888888888888s", "%Y-%70000d", "%99999999999999999999999d", "%%%70000", "ok %5Y"] {
  match time.format(0, format, utc: true) {
    Ok(text) => print "ok ${text}"
    Err(error) => print "err ${error.message}"
  }
}
