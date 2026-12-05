proc f() [process] -> Str {
  let c = run.capture --text printf hi
  c.stdout
}
print ${f()}
