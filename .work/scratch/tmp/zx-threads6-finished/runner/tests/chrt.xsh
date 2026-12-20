proc task_ids(pid: Int) [process, error] -> List[Int]? {
  if let Ok(threads) = process.threads(pid) {
    let rows: List[ProcessThread] = threads |> collect()
    let ids = collect {
      for row in rows {
        yield row.thread_id
      }
    }
  
    if ids.is_empty() { null } else { ids |> sort }
  } else {
    null
  }
}
test test_task_ids {
  let me = process.current_pid()?
  assert me in (task_ids(me) ?? [])
}
