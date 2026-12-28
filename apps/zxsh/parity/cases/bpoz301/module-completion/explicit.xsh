proc notify() [io] -> Unit { print "ran" }
proc report(value: Result[Any]) [io] { print ${value is Ok(_)} }
report(notify())
