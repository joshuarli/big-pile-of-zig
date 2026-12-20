match toml.decode("not toml [") {
  Ok(_) => print "ok"
  Err(err) => print $err.message
}
