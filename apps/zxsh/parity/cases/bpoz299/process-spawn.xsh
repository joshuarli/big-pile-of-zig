let shell = p"/bin/sh"
let current = process.group_id()?
for choice in [{detach: false, new_session: false, same_group: false}, {detach: true, new_session: false, same_group: false}, {detach: false, new_session: true, same_group: false}, {detach: false, new_session: false, same_group: true}] {
  let plan = process.command_argv(shell, ["sh", "-c", "exec sleep 10"], detach: choice.detach, new_session: choice.new_session, same_group: choice.same_group, ignore_hup: true, cpu_max: 50)
  let child = process.spawn(plan)?
  print (child.command) (child.argv) (child.detach) (child.new_session) (child.ignore_hup)
  print (process.group_id(child.pid)? == current) (process.session_id(child.pid)? == child.pid)
  process.kill(child.pid, signal: "HUP")?
  process.kill(child.pid, signal: "0")?
  process.kill(child.pid, signal: "TERM")?
}
let incompatible = process.command_argv(shell, ["sh"], detach: true, same_group: true)
if let Err(failure) = process.spawn(incompatible) { print (failure.message) }
let missing = process.command_argv("/no-such-bpoz299-executable", ["missing"])
if let Err(failure) = process.spawn(missing) { print (failure.message) }
var attempts = 0
while attempts < 100 {
  if (fs.children(p"tmp", stat: false)? |> count()) == 0 { break }
  attempts += 1
  time.sleep(10ms)?
}
assert (fs.children(p"tmp", stat: false)? |> count()) == 0
