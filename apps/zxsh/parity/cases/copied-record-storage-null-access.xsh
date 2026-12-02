pure replace(value) { var local = value; local = {name: "updated"}; local }
let result = replace(null)
print ${result.name}
