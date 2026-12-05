let command = process.command_argv(p"/usr/bin/printf", [p"printf", "%s\n", "mixed"])
let status = process.run(command)?
assert status.ok
