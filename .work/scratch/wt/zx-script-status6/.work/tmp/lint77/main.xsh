const person = {name: "n"}
const dir = p"/tmp"
let title = "{person.name}"
let joined = p"{dir}/part"
const inert = r"{person.name}"
let missing = "{person.name} {unbound}"
const call = "{person.name.len()}"
const escaped = "{{person.name}}"
print $title $joined $inert $missing $call $escaped
