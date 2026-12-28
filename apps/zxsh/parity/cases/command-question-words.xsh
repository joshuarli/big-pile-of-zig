# `??` in a command is a word's text, not the fallback operator, and a single `?` ends the command.
let x = "v"
let parts = ["l", "m"]
let taken = run.text /bin/echo a ?? "zz"
print f"[{taken.trim()}]"
let trimmed = (run.text /bin/echo a?? b??c ?? ?).trim()
print f"[{trimmed}]"
print a ?? "b" ??
run /bin/echo ${x}?? "q"?? @parts?? (x)??
run /bin/echo ?? ?
run /bin/echo a ?? | run cat
let status = run.status /bin/echo $x ?? 3
print f"{status == run.status /bin/true}"
for line in run.stream --text /bin/echo a ?? b { print $line }
let child = spawn run /bin/echo spawned ?? c ?
let _ = wait child ?
