let plan = process.command_argv(p"/bin/cat", ["cat"], p".", {}, p"input", p"out", p"err")
let st = process.run(plan)?
print (st.shell_code()?)
