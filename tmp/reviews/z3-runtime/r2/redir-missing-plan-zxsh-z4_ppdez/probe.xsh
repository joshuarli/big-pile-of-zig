let plan = process.command_argv(p"/not-a-z3-command", ["cmd"], stdout: p"log")
let _ = process.run(plan)
print (p"log".exists()?)
