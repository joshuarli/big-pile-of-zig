p"plain".write("data")?
proc main() [process, error] {
  let c = run.capture --text ./plain
  print ${c.status.ok}
}
