proc foreign(lock_path: Path) [fs, error] -> Result[FsLock] {
  let locks = [lock_path, fp"{lock_path}.other"] |> par-map(jobs: 2) { |item| fs.lock(item)? }
  locks[0]
}
proc leave(lock: FsLock) [fs] -> Int {
  let ignored = with held = lock { return 7 }
}
proc fail_after_body(lock: FsLock) [fs] -> Result[Int] {
  with held = lock { 3 }
}
tempdir dir {
  let lock = foreign(fp"{dir}/lock")?
  print ${leave(lock)}
  match fail_after_body(lock) {
    Ok(v) => print $v
    Err(e) => print $e.message
  }
  let result = with first = fs.lock(fp"{dir}/first")?, held = lock, last = fs.lock(fp"{dir}/last")? {
    fs.unlock(last)?
    4
  }
  match result {
    Ok(v) => print $v
    Err(e) => print $e.message
  }
  let available = fs.lock(fp"{dir}/first", nonblocking: true)?
  fs.unlock(available)?
}
