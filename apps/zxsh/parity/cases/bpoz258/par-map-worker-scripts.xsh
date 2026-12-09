# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:20-23 and 437-454: workers of a multi-worker par-map stage run nested scripts through test.expect while they hold their own locks; the caller's lock and root are not theirs.
proc lock_available(ctx: TestContext, lock_path: Path) [fs, process, error] -> Result[Bool] {
  let output = test.expect(ctx, "print (fs.lock(Path(args[0]), nonblocking: true) is Ok(_))", status: 0, args: [lock_path])?
  output.stdout.trim() == "true"
}

test worker_scripts { |ctx|
  let dir = test.temp_dir(ctx, name: "worker-scripts")?
  let parent_lock = fs.lock(fp"{dir}/parent")?
  defer fs.unlock(parent_lock)
  let parent_root = fs.tempdir()?
  defer parent_root.close()
  let results = [1, 2, 3] |> par-map(jobs: 3) { |item|
    let local_lock = fs.lock(fp"{dir}/worker-{item}")?
    defer fs.unlock(local_lock)
    let rejected_unlock = fs.unlock(parent_lock) is Err(_)
    let rejected_close = parent_root.close() is Err(_)
    let still_held = ! lock_available(ctx, local_lock.path)?
    let output = test.expect(ctx, "print args[0]", status: 0, args: [f"{item}"])?
    rejected_unlock and rejected_close and still_held and output.stdout.trim() == f"{item}"
  }
  assert results == [true, true, true]
  assert ! lock_available(ctx, parent_lock.path)?
  assert parent_root.exists(p".")?
  assert lock_available(ctx, fp"{dir}/worker-1")?
}

