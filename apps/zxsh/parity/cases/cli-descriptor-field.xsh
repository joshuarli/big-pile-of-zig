const commands = {build: {positionals: ["root"]}, clean: {positionals: ["count"], types: {count: "Int"}}}
let parsed = cli.commands(["build", "x"], commands)?
let root: Str = parsed.root
