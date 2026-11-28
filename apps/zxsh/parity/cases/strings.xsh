const name = "wörld"
let count = 3
let line = f"hello {name}: {count + 1} {{braces}} {count > 2}"
print $line
print "tab\there" "quote\"q" "dollar\$" "back\\slash"
print ${"ab" + "cd"} ${"apple" < "banana"} ${"b" == "b"} ${"a" != "a"}
print pre${count}post "$name-suffix"
eprint "to stderr" ${count * 2}
var acc = ""
acc += "x"
acc += "y"
print $acc
