const commands = {a: {positionals: ["one"]}, b: {aliases: ["a"]}}
let _ = cli.commands([], commands)
