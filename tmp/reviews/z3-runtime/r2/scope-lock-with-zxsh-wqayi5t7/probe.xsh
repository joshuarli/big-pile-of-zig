with lock = fs.lock(p"held", nonblocking: true)? {
  print (fs.lock(p"held", nonblocking: true) is Err(_))
}
print (fs.lock(p"held", nonblocking: true) is Ok(_))
