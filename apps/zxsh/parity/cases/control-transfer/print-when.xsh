proc show(verbose: Bool) {
  print "copying" when verbose
  print "quiet" unless verbose
  eprint "to stderr" when verbose
  print "when" "unless" when verbose
  print when verbose
  print "end"
}

show(true)
show(false)
