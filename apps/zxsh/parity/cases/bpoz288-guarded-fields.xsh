let plan = process.command_argv("/bin/true", ["/bin/true"])
assert process.run(plan)?.ok
assert process.run(plan)?.success
let failure: Error? = error.failure("bad")
let errno: Int? = failure?.errno
assert errno == null
let absent: Error? = null
let none: Int? = absent?.errno
assert none == null
print "ok"
