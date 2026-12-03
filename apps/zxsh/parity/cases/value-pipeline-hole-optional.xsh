proc input() [] -> Str { print "input"; "a" }
proc receiver() [] -> Str? { print "receiver"; null }
proc other() [] -> Str { print "other"; "b" }
let selected = input() |> receiver()?.replace(_, with: other())
print (selected ?? "missing")
proc present() [] -> Str? { print "present"; "a" }
let changed = input() |> present()?.replace(_, with: other())
print (changed ?? "missing")
let direct = present()?.replace("a", with: "b")
assert direct == "b"
