let h = spawn run sh -c "trap '' TERM; echo ready; sleep 30" ?
let pid = h.pid
time.sleep(300ms)
let started = time.now()
h.cancel(signal: "TERM", kill_after: 200ms)?
let elapsed = time.now() - started
print "${elapsed >= 150 and elapsed < 5000}"
print "${process.list()? |> any .pid == pid}"
let other = spawn run sleep 30 ?
match other.cancel(signal: "BOGUS") {
  Ok(_) => print "unexpected"
  Err(e) => print $e.message
}
