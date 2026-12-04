type Chosen = {command: Str}
type First = {one: Str}
type Second = {two: Str}
const commands = {a: {aliases: ["b", "c-d"], positionals: ["one"]}, b: {positionals: ["two"]}}
proc dynamic() [] -> Record { commands }
for word in ["a", "b", "c-d"] {
  let parsed = cli.commands([word, "x"], commands)?
  print ${parsed.command} ${parsed.action}
  let again = cli.commands([word, "y"], dynamic())?
  let chosen = again.require(Chosen)?
  print ${chosen.command}
}
let other = cli.commands(["b", "z"], dynamic())?
let second = other.require(Second)?
print ${second.two}
let aliased = cli.commands(["c-d", "w"], dynamic())?
let first = aliased.require(First)?
print ${first.one}
