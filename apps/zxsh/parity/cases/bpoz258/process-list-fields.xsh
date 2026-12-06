# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:559-566 and crates/xsh-registry/src/records.rs process_entry_type: every process.list entry carries Rust's fields, including status.
let pid = process.current_pid()?
let live = process.list()? |> any { |entry|
  entry.pid == pid and entry.status != "Z"
}
print $live
for me in process.list()? {
  if me.pid == pid {
    let owner: Str = me.user
    print (owner.count_chars() > 0)
    print $me.status
    print (me.uid >= 0 and me.parent_pid > 0)
    print (me.start_time.count_chars())
    print (me.start_time.ends_with("Z") and me.start_time_ms > 0 and me.runtime_seconds >= 0)
    let none: Int? = me.user_ticks
    print (none == null)
    print (me.tty == null and me.system_ticks == null and me.cpu_ticks == null and me.start_ticks == null)
    print (me.ticks_per_second == null and me.rss_bytes == null and me.vsize_bytes == null and me.pgrp == null)
    print (me.session == null and me.tty_number == null and me.nice == null and me.priority == null)
    print (me.thread_count == null and me.processor == null and me.argv0.count_chars() > 0 and me.argv.count_chars() > 0)
  }
}
