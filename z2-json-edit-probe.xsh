let x = json.set(value: {a: 1}, path: ["a"], replacement: 2)?
print (json.encode(x)?)
let y = json.remove(value: x, path: ["a"])?
print (json.encode(y)?)
let z = json.set(x, ["missing", "a"], 2)?
