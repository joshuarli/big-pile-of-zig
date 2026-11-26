let marker = "not-run: Linux-only observation normalized"
if system.uname()?.sysname == "Linux" {
  match linux.sample(proc_root: p"inputs") {
    Ok(_) => { assert false, "malformed sample was accepted" }
    Err(_) => {}
  }
  print $marker
} else {
  print $marker
}
