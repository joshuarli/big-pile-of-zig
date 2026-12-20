stream items() [process, error] -> Stream[Int] {
  let child = spawn run tail -f /dev/null ?
  let pid = child.pid
  yield 1
  child.cancel(signal: "KILL", kill_after: 0ms)
  yield pid
}
for i in items() {
  if i == 1 { print first } else { assert process.kill(i, signal: "0") is Err(_); print stopped }
}
