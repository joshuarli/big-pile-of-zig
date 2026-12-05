proc foreign(lock_path: Path) [fs, error] -> Result[FsLock] {
  let locks = [lock_path, fp"{lock_path}.other"] |> par-map(jobs: 2) { |item| fs.lock(item)? }
  locks[0]
}

tempdir dir {
  let stale = foreign(fp"{dir}/foreign")?
  let owned = fp"{dir}/owned"
  let outcome = try {
    let value = with live = fs.lock(owned, nonblocking: true)?, held = stale {
      defer { print "body defer" }
      assert 1 == 2, "assertion stays primary"
      3
    }?
    value
  }
  match outcome {
    Ok(value) => print $value
    Err(e) => print $e.message
  }
  let released = fs.lock(owned, nonblocking: true)?
  fs.unlock(released)?
}
