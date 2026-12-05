tempdir dir {
  let lock_path = fp"{dir}/held"
  let lock = fs.lock(lock_path, shared: true)?
  let second = fs.lock(lock_path, nonblocking: true, shared: true)?
  print ${lock.path == lock_path} ${lock.shared}
  let contention = fs.lock(lock_path, nonblocking: true)
  print ${contention is Err(_)}
  fs.unlock(second)?
  fs.unlock(lock)?
  let exclusive = fs.lock(lock_path, nonblocking: true)?
  print ${exclusive.shared}
  let alias = exclusive
  fs.unlock(exclusive)?
  match fs.unlock(alias) {
    Ok(_) => print "active"
    Err(e) => print $e.message
  }
}
