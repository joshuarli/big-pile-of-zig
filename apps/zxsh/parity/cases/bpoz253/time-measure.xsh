let m = time.measure(process.command_argv("sh", ["sh","-c","echo hi; exit 3"]))?
print ${m.status.exited_with(3)}
print ${m.duration_ms >= 0 and m.user_ns >= 0 and m.system_ns >= 0}
print ${m.wall_ns >= m.duration_ms * 1000000}
let q = time.measure(process.command_argv("sh", ["sh","-c","echo quiet; echo e >&2"]), quiet: true)?
print $q.status.exited_with(0)
let x = time.measure(process.command_argv("/nonexistent/x", ["x"]))?
print $x.status.exited_with(127)
let r = time.measure(command: process.command_argv("sh", ["sh","-c","echo loud"]), quiet: false)?
print $r.status.exited_with(0)
let o = time.measure(process.command_argv("sh", ["sh","-c","echo redirected"], stdout: p"out.txt"), quiet: true)?
print $o.status.exited_with(0)
print p"out.txt".read_text()?
let t = time.measure(process.command_argv("sleep", ["sleep","5"], timeout: 100ms))
if let Err(e) = t { print f"failed {e.message}" } else { print "no" }
