let status = process.run(process.command_argv("sh", ["sh", "-c", "exit 7"]))?
assert status.exited_with(7)
