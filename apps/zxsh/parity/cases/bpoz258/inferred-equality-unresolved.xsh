# Origin: BPOZ-258, XSH 2c92eebef: `==` on the item of an empty list local that nothing settles leaves only the local-inference error.
proc main() [process, error] -> Unit {
  var xs = []
  for p in xs {
    let same = "x" == p
    print $same
  }
  print "end"
}
main()
