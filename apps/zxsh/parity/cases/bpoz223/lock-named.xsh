proc scoped() [fs, error] -> Result[Unit] {
  let held = fs.lock(p"lock", nonblocking: true)?
  print $held.path
}
scoped()?
print (fs.lock(p"lock", nonblocking: true) is Ok(_))
