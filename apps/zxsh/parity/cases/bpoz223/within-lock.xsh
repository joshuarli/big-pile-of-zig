let result = within 5s { fs.lock(p"lock", nonblocking: true)? }
let held = result?
print (fs.lock(p"lock", nonblocking: true) is Ok(_))
fs.unlock(held)?
