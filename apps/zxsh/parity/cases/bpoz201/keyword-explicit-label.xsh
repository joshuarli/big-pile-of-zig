type Entry = {type: Int}
let {type: declared} = Entry(type: 7)
let row = {type: declared, declared}
print ${row.type} ${row.declared}
