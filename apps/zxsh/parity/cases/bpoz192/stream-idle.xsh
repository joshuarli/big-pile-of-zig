let exe = applet.current_exe()?
p"stream-idle-child.xsh".write(r"""defer { print "cleanup" }
let rows = run.stream --text sh -c "echo \$\$ > ready.tmp && mv ready.tmp ready; sleep 5; touch late"
while !p"ready".exists() { time.sleep(5ms) }
process.kill(process.current_pid()?, "TERM")?
for row in rows { print $row }
print "unreachable"
""")?
let child = run.capture --text $exe stream-idle-child.xsh
assert child.status.shell_code()? == 3
assert child.stdout == "cleanup\n"
assert "process work was canceled by signal 15" in child.stderr
let pid = p"ready".read_text()?.trim().parse_int()?
assert process.kill(pid, "0") is Err(_)
assert p"late".exists()? == false
p"ready".remove()?
for line in child.stderr.split("\n") {
  if line != "" and !(line.starts_with("cleanup error [io] at ") and line.ends_with("stream-idle-child.xsh:2:12: Operation not permitted (os error 1)")) {
    io.write_stderr(line + "\n")?
  }
}
