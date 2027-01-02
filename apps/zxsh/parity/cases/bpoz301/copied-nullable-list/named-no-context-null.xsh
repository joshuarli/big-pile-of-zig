pure keep(value) { value }
let nullable = keep(value: [null])
print ${nullable[0] == null}
