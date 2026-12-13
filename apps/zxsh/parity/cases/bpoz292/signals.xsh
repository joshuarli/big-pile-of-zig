if let Err(e) = unix.take_signals() { print (e.message) }
for name in ["CHLD", "STOP", "KILL", "bad"] {
  if let Err(e) = unix.signal_setup([name]) { print (e.message) }
}
unix.signal_setup(["sigusr1", "USR1", "TERM"])?
process.kill(process.current_pid()?, signal: "USR1")?
time.sleep(20ms)?
assert unix.take_signals()? == ["USR1"]
assert unix.take_signals()? == []
if let Err(e) = unix.signal_setup([]) { print (e.message) }
