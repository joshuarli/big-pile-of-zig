error CopyError = Invalid
error IwError = Errno(code: Int, text: Str) | Missing
proc classify(failure) {
  if failure is CopyError.Invalid { print "invalid" } else { print "other" }
}
proc report(failure) -> Int {
  match failure {
    IwError.Missing => 1
    else => 2
  }
}
proc exhaustive(failure) -> Int {
  match failure {
    IwError.Errno {code, text} => code
    IwError.Missing => 1
  }
}
classify(5)
report(5)
exhaustive(5)
