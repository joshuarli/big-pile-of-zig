match fs.tempdir_in(p"/definitely-missing-zxsh-parent") {
  Ok(_) => print "unexpected"
  Err(failure) => print f"errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message}"
}
