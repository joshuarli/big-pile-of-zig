type Reader = proc(name: Str) [env] -> Str
type State = {read: Reader, label: Str}
proc fetch(name: Str) [env] -> Str { env.get_or(name, "none") }
let state: State = {read: fetch, label: "x"}
proc denied() [] -> Str { state.read("HOME") }
