pure first(value) { value }
pure second(value) { value }
proc select() [io] -> Bool { print "select"; false }
proc argument() [io] -> Str { print "argument"; "ok" }
let chosen = if select() { (first) } else { (second) }
print ${chosen(argument())}
