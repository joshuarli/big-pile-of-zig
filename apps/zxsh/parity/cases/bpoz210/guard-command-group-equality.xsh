let plan = process.command_argv("true", ["true"])
assert plan == process.command_argv("true", ["true"], same_group: false)
guard plan != process.command_argv("true", ["true"], same_group: true) else { exit 7 }
