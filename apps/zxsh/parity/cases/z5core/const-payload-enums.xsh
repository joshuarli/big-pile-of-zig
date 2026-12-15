enum Key { Cancel, Text(Str), Function(Int) }
enum KeyMode { Browsing, Editing, Always }
type KeyBinding = {mode: KeyMode, keys: List[Key], names: Str}
const KEY_BINDINGS: List[KeyBinding] = [
  {mode: Always, keys: [Cancel], names: "Ctrl-C EOF"},
  {mode: Browsing, keys: [Text("q"), Text("Q")], names: "q Q"},
]
const TWO: List[Key] = [Cancel, Function(3)]
type B = {keys: List[Key]}
const THREE: B = {keys: [Text("x")]}
for b in KEY_BINDINGS { print "${b.names} ${b.keys.len()}" }
print (TWO.len() + THREE.keys.len())
print (KEY_BINDINGS[1].keys[0] == Text("q"))
