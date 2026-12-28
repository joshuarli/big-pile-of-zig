proc notify() [io] { print "ran" }
proc report(value: Result[Unit]) [io] { print ${value is Ok(_)} }
report(notify())
