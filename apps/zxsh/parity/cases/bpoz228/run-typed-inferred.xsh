proc go(flag: Bool) {
  if flag { run false } else { run true }
}
let r: Result[Unit, ProcessError] = go(true)
match r { Err(failure) => print $failure.message; Ok(_) => print "unreachable" }
