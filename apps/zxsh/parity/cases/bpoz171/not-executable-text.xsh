p"plain".write("data")?
proc main() [process, error] {
  let t = run.text ./plain
  print $t
}
