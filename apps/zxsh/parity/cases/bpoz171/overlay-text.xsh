proc main() [process, error] {
  let t = run.text FOO=bar printenv FOO
  print "[${t}]"
}
