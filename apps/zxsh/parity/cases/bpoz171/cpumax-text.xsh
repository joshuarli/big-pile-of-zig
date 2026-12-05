proc main() [process, error] {
  let t = run.text --cpumax=50 echo ok
  print $t
}
