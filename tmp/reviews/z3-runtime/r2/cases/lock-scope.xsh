proc scoped() [fs, error] -> Result[Unit] {
  let _ = fs.lock(p"lock", nonblocking: true)?
}
scoped()?
print (fs.lock(p"lock", nonblocking: true) is Ok(_))
