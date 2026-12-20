proc first_id(pid: Int) [process, error] -> Int? {
  if let Ok(threads) = process.threads(pid: pid) {
    let rows: List[ProcessThread] = threads |> collect()
    if rows.is_empty() { null } else { rows[0].thread_id }
  } else { null }
}
let me = process.current_pid()?
assert first_id(me) == me
assert first_id(0) == null

