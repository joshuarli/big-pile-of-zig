match fs.tempdir() {
  Ok(_) => print "unexpected"
  Err(failure) => print f"errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message}"
}
