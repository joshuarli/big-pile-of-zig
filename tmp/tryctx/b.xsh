proc f() [process, error] -> Str {
  let c = run.capture --text printf hi
  c.stdout
}
print f()
