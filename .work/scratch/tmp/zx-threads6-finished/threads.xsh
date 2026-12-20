let me = process.current_pid()?
let rows = process.threads(me)? |> collect()
assert rows[0].pid == me and rows[0].thread_id == me and rows[0].owner_pid == me
assert rows[0].command != "" and rows[0].thread_name != "" and rows[0].status != ""
assert rows[0].argv0 != "" and rows[0].argv != "" and rows[0].user != ""
assert rows[0].parent_pid >= 0 and rows[0].start_time.count_chars() == 20 and rows[0].start_time_ms > 0 and rows[0].uid >= 0 and rows[0].runtime_seconds >= 0
assert process.threads()? |> any .owner_pid == me
assert (process.threads(2147483647)? |> count()) == 0
for id in [-1, 0, 2147483648] {
  if let Err(e) = process.threads(id) { print ${e.message} } else { assert false }
}
