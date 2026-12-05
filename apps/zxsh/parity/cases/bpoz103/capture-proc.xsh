proc grab() {
  let out = run.bytes yes
  print "unreachable ${out.len()}"
}
print "start"
grab()
