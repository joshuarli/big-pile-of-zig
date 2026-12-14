type Entry = {name: Str, help: List[Str]}
const COMMANDS: List[Entry] = [
  {name: "list", help: ["List wireless devices."]},
  {name: "phy", help: []},
]
assert COMMANDS[0].help == ["List wireless devices."]
assert COMMANDS[1].name == "phy"
assert COMMANDS[1].help.is_empty()
