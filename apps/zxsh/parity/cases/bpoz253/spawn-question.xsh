proc f() [process, error] {
  let hs = [spawn run sleep 0 ?, spawn run sleep 0?]
  print ${hs.len()}
  let h = (spawn run sleep 0 ?)
  let one = [spawn run sleep 0 ?]
  print ${one.len()}
}
f()
let a = (run.text echo grouped ?)
print $a
