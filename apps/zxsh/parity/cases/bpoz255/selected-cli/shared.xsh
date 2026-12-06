##! A dependency shared by two commands.
proc initialize() [io] -> Int { print "shared"; 4 }
let initialized = initialize()
## Value from the shared initializer.
export pure value() { initialized }
