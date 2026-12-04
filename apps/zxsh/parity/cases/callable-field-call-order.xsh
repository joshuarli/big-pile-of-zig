type Reader = proc(name: Str) [io] -> Str
type State = {read: Reader, label: Str}
proc fetch(name: Str) [io] -> Str { print f"got {name}"; name }
proc arg() [io] -> Str { print "arg"; "A" }
var state: State = {read: fetch, label: "x"}
print ${state.read(arg())}
print ${state.read(name: "B")}
let s2 = state
print ${s2.read("C")}
print $state.label
