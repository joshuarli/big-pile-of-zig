proc f() [process, error] {
  let child = spawn run cat < b"literal bytes\n" -u ?
  let _ = wait child?
  print done
}
f()
