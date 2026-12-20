match module.load(p"0.xsh") {
  Ok(_) => print "ok"
  Err(failure) => print $failure.message
}
