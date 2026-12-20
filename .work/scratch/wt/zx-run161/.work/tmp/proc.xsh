proc f() [process,error] {
  run.status true > /dev/null
}
let v = f()
assert v.success
