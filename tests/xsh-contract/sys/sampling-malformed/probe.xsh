if system.uname()?.sysname == "Linux" {
  match linux.sample(proc_root: p"inputs") {
    Ok(_) => { print "unexpected-ok" }
    Err(_) => { print "error" }
  }
} else {
  print "not-run: Linux sampling"
}
