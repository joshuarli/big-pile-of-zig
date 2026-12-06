##! An independent dependency.
proc initialize() [io] -> Int { print "independent"; 6 }
let initialized = initialize()
## Value from the independent initializer.
export pure value() { initialized }
