test test_threads {
  let me = process.current_pid()?
  assert process.threads(me)? |> any .owner_pid == me
  assert (process.threads()?
    |> where .pid > 0 and .owner_pid > 0 and .thread_id > 0 and .parent_pid >= 0 and .argv0 != "" and .uid >= 0 and .start_time.count_chars() == 20 and .start_time_ms > 0 and .runtime_seconds >= 0
    |> count()) > 0
  if let Ok(threads) = process.threads(pid: me) {
    var last = 0
    for task in threads {
      assert task.thread_id > last and task.pid == task.thread_id and task.owner_pid == me
      last = task.thread_id
    }
    assert last >= me
  } else { assert false }
}
