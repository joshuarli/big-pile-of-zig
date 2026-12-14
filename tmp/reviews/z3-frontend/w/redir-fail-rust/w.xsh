let plan = process.command_argv(p"/bin/true", ["x"], p".", {}, b"", p"/does-not-exist/out", p"err")
if let Err(failure) = process.run(plan) { print $failure.message } else { print "ok" }
