proc f() [process] -> Bool {
  let s = run.status --accept=[1] false
  s.ok
}
print ${f()}
