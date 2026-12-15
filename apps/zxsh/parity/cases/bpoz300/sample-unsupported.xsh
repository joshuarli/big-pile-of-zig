if let Err(e) = linux.sample(proc_root: p"/nonexistent/proc") { print $e.message }
print (linux.sample()?.uptime_ms > 0)
