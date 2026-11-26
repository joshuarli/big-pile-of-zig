let re = rx"([A-Z]+)-(\d+)"
print f"matches={re.matches("ERR-42")}"
let caps = re.captures("ERR-42")
print f"c0={caps[0]} c1={caps[1]} c2={caps[2]}"
let found = re.find("ERR-42 OK-7")
print f"n={found.len()} e0={found[0].end} s0={found[0].start}"
print f"replace={re.replace("ERR-42", with: "$1:$2")}"
let dynamic = regex.compile("[0-9]+")?
print f"dynamic={dynamic.matches("42")}"
