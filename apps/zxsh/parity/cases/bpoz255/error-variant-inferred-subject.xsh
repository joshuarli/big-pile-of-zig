error CopyError = Invalid
error IwError = Errno(code: Int, text: Str) | Missing

proc report(failure) {
  if let CopyError.Invalid {message} = failure { print $message } else { print "other" }
}
proc classify(failure) {
  if failure is CopyError.Invalid { print "invalid" } else { print "other" }
}
proc classify_annotated(failure: Error) {
  if failure is CopyError.Invalid { print "invalid" } else { print "other" }
}
proc code_of(failure) -> Int {
  match failure {
    IwError.Errno {code, text} => { code }
    IwError.Missing => 1
    else => { 2 }
  }
}
proc bound(failure) -> Int {
  match failure {
    IwError.Missing => 1
    other => { 2 }
  }
}
proc guarded(failure) -> Int {
  match failure {
    IwError.Missing => 1
    IwError.Errno {code, text} if code > 3 => code
    else => 2
  }
}
proc exhaustive(failure) -> Int {
  match failure {
    IwError.Errno {code, text} => code
    IwError.Missing => 1
  }
}
proc tail_block(n: Int) -> Int {
  match n {
    3 => { n }
    else => { 0 }
  }
}

let invalid: Error = CopyError.Invalid("bad copy")
let other: Error = error.failure("plain")
let errno: Error = IwError.Errno(7, "busy")
let missing: Error = IwError.Missing()
report(invalid)
report(other)
classify(invalid)
classify(other)
classify_annotated(invalid)
classify_annotated(other)
print f"{code_of(errno)} {code_of(missing)} {code_of(other)}"
print f"{bound(errno)} {bound(missing)} {bound(IwError.Missing())}"
print f"{guarded(errno)} {guarded(missing)} {guarded(IwError.Errno(2, "low"))}"
print f"{exhaustive(IwError.Errno(9, "x"))} {exhaustive(IwError.Missing())}"
print ${tail_block(3)}
match errno {
  IwError.Errno {code, text} => print f"{code} {text}"
  else => print "no"
}
