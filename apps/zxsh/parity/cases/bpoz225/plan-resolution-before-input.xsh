let plan = process.command_argv("./missing", ["probe"], stdin: p"absent-input", stdout: p"absent-output")
let status = process.run(plan)?
print (status.ok)
