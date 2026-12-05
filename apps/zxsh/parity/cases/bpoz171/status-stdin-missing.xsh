proc f() [process] {
  let s = run.status cat < missing
  print ${s.ok}
}
f()
