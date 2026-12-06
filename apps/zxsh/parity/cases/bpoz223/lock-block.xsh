if true {
  let held = fs.lock(p"lock", nonblocking: true)?
  print $held.path
}
print (fs.lock(p"lock", nonblocking: true) is Ok(_))
