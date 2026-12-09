proc who() [process] -> Result[Int] {
  return Ok(user.current()?.uid + unix.id()?.uid + fs.umask()?)
}
print "${who()?}"
