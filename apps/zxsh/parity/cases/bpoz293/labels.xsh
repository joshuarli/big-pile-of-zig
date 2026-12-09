let a = unix.set_credentials(0, 0, [0])
let c = unix.set_groups(["0"])
let d = unix.duplicate_fd(0, 3, 4)
print "unreached"
