var outcome: Result[Status, Error]? = null
let ran = try { process.run(process.command_argv("/bin/true", ["true"]))? }
outcome = ran
assert outcome != null
