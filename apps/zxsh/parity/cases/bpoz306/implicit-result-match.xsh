proc rotate(dir: Path) {
  let _ = fp"{dir}/missing.log".read_text()?
}
tempdir dir {
  match rotate(dir) {
    Ok(_) => print "rotated"
    Err(_) => print "failed"
  }
}
