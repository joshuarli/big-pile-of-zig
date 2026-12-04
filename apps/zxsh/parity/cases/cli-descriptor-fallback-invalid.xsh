const commands = {a: {positionals: ["one"]}}
const fallback = {types: {x: "Nope"}}
let _ = cli.commands([], "a", commands, fallback)
