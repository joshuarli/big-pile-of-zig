proc enter() [fs, error] -> Result[Int] {
  linux.chroot(p"/")?
  Ok(1)
}
print "x"
