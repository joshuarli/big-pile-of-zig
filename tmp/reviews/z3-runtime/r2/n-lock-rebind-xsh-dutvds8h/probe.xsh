var first = fs.lock(p"a", nonblocking: true)?
first = fs.lock(p"b", nonblocking: true)?
print (fs.lock(p"a", nonblocking: true) is Ok(_))
