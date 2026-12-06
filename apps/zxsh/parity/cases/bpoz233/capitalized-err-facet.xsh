match p"missing.log".read_text() {
  Ok(_) => print "ok"
  Err(NotFound) => print "caught"
}
