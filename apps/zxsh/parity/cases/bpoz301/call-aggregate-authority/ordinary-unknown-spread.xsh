proc other(name:Str="default") { print $name }
let start=other
let names=["x"]
start(@names)
