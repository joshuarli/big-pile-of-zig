type Reader = proc(name: Str) -> Str
type State = {read: Reader, label: Str}
proc fetch(name: Str) -> Str { name }
let state: State = {read: fetch, label: "x"}
proc denied() [] -> Str { state.read("HOME") }
