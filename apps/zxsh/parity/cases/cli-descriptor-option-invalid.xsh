const commands = {a: {positionals: ["one"]}, b: {options: {jobs: "Nope"}}}
let _ = cli.commands([], commands)
