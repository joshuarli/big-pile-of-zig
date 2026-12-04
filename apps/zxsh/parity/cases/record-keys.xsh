let closed = {z: 1, a: 2}
let erased: Record = closed
pure keys(input) { input.keys() }
print ${closed.keys().join(",")} ${erased.keys().join(",")} ${keys(closed).join(",")}
