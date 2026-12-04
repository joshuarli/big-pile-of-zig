const commands = {build: {positionals: ["root"]}}
let parsed = cli.commands(args, commands)?
print ${parsed.command}
