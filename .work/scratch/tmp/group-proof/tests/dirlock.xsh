test directory_lock { |ctx|
  let dir = test.temp_dir(ctx)?
  let held = fs.lock(dir)?
  assert fs.lock(dir, nonblocking: true) is Err(_)
  fs.unlock(held)
  assert fs.lock(dir, nonblocking: true) is Ok(_)
  let link = fp"{dir}/link"
  link.symlink(to: dir)?
  test.error_kind(fs.lock(link, nonblocking: true), "fs-lock")?
  test.error_kind(fs.lock(fp"{link}/", nonblocking: true), "fs-lock")?
}
