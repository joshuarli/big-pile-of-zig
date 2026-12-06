proc main() [process, error] {
  let n = -2
  let t = run.text --cpumax=n echo ok
  print $t
}
