let lock = fs.lock(p"lock", nonblocking: true)?
fs.unlock(lock)?
print $lock.path
