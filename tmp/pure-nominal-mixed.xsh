error First = Bad
error Second = Bad
pure mixed(flag: Bool) { return Err(First.Bad()) when flag; Err(Second.Bad()) }
print "before"
let _ = mixed(true)
