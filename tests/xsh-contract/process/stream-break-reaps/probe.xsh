var pid = 0
let rows = run.stream --text sh -c "printf '%s\\n' $$; exec sleep 30 2>/dev/null"?
for row in rows {
  pid = row as Int
  break
}
print f"valid={pid > 0}"
let gone = process.kill(pid, signal: "0") is Err(_)
print f"gone={gone}"
