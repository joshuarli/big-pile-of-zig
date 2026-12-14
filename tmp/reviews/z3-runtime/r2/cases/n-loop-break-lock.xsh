for i in [1, 2] {
  let held = fs.lock(p"lock", nonblocking: true)?
  print $i
  if i == 1 { continue }
}
print (fs.lock(p"lock", nonblocking: true) is Ok(_))
