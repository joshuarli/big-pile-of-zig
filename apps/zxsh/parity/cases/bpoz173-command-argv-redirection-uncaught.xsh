let missing = process.command_argv(p"/bin/sh", ["sh", "-c", "cat"], stdin: p"nowhere")
print (process.run(missing)?.exit_code()?)
