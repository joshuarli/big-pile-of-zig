let pid = args[0] as Int
unix.kill_process_group(pid, "TERM")?
