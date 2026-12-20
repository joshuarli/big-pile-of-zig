match fs.sync_path(p"x.txt", mode: "invalid") {
  Ok(_) => print "ok"
  Err(failure) => print f"errno {failure.errno ?? -1} message {failure.message}"
}
