proc main() [process, error] {
  run --accept=[0,1] grep pattern file ?
  let status = run.status --accept=[0,1] grep pattern file
  if status.exited_with(1) { print "no rows" }
}
