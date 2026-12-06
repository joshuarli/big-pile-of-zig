proc status_value() [process, error] -> Result[Unit] {
  let s = run.status sh -c "exit 3" ?
  print ${s.exited_with(3)}
  return Ok()
}
status_value()?
let bound = run.status false ?
print ${bound.exited_with(1)}
let text = run.text echo hi ?
print $text
run.text echo dropped ?
run.text echo bare
print "end"
