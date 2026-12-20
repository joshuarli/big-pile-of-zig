enum Choice { A, B }

match A {
  A => print "yes"
  B => print "no"
}

match A {
  A => assert true
  B => assert false
}
