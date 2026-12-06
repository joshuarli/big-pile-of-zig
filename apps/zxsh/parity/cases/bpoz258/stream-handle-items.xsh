# Origin: BPOZ-258, XSH 2c92eebef tests/fixtures/runtime/resource_producers.xsh: producers yield owned handles, delegate them, and each yielded handle belongs to its consumer.
stream children() [process, error] -> Stream[ProcessHandle] {
  yield spawn run sleep 30 ?
  yield spawn run sleep 30 ?
}
stream delegated_children() [process, error] -> Stream[ProcessHandle] {
  yield @children()
}
stream roots() [fs, error] -> Stream[FsRoot] {
  yield fs.tempdir()?
  yield fs.tempdir()?
}
stream delegated_roots() [fs, error] -> Stream[FsRoot] {
  yield @roots()
}
stream locks(lock_paths: List[Path]) [fs, error] -> Stream[FsLock] {
  for lock_path in lock_paths { yield fs.lock(lock_path)? }
}
let kids = delegated_children() |> collect()
for child in kids {
  print (process.list()? |> any .pid == child.pid)
  child.cancel(kill_after: 0ms)?
}
let kept = delegated_roots() |> take(1)
print kept.len()
for root in kept {
  print root.exists(p".")?
  root.close()?
}
let dir = fs.tempdir()?
let base = dir.host_path()?
let lock_path = fp"{base}/lock"
let held = locks([lock_path, fp"{base}/unused"]) |> take(1)
print held.len()
print (fs.lock(lock_path, nonblocking: true) is Ok(_))
fs.unlock(held[0])
print (fs.lock(lock_path, nonblocking: true) is Ok(_))
