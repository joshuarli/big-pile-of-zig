let empty = ini.encode({})?
print $empty
let ordered = ini.encode({b: "2", a: "1"})?
print $ordered
let globals_section = ini.encode({Global: "root", server: {Host: "worker"}})?
print $globals_section
let names = ini.encode({s: {Host: "1", host: "2"}})?
print $names
let names_reversed = ini.encode({s: {host: "2", Host: "1"}})?
print $names_reversed
let sections = ini.encode({s2: {b: "2"}, s1: {a: "1"}})?
print $sections
let empty_section = ini.encode({s: {}})?
print $empty_section
