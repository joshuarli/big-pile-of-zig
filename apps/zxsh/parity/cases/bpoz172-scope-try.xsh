let caught = try {
  cd (p"missing") { print "unreachable" }?
  7
}
match caught {
  Ok(n) => print $n
  Err(e) => print $e.message
}
