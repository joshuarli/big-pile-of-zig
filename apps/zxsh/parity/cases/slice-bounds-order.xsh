proc receiver() [io] -> Str { print "receiver"; "aé🦀z".upper() }
proc bound(label: Str, value: Int) [io] -> Int { print $label; value }
let part = receiver()[bound("start", 1)..bound("end", 3)]
assert part == "É🦀"
print "ok"
