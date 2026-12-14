error Failure = Bad
pure choose(flag: Bool, unused) { return Err(Failure.Bad()) when flag; 7 }
let _ = choose(false, "x")
