proc notify() [io] { print "ran" }
proc report(value: Result[Int]) [io] { print ${value is Ok(_)} }
report(notify())
