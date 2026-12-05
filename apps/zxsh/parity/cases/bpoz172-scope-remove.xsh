proc cleanup() [fs, error] -> Result[Int] {
  tempdir root at p"sealed" {
    fp"{root}/file".write("kept")?
    root.chmod(0o500)?
    7
  }
}
match cleanup() {
  Ok(n) => print $n
  Err(e) => print ${"Permission denied" in e.message}
}
p"sealed".chmod(0o700)?
