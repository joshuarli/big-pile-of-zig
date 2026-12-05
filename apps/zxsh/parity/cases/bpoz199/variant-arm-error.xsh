error E = Usage | Other(code: Int)
let failure: E = .Usage("x")
match failure {
  E.Usage => print "usage"
  .Other {code} => print "other"
}
