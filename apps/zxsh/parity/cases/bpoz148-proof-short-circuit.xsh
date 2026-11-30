type R = {x: Str?}
pure accept(s: Str) -> Bool { s != "" }
proc main() [io] {
 let r: R = {x: "ready"}
 let available = r.x != null
 let accepted = available and accept(r.x)
 guard accepted else { return }
 let checked: Str = r.x
 print $checked
}
