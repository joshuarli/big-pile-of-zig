pure name(value) { value?.name }
type Row = {count: Int}
let row: Row? = {count: 1}
let found = name(row)
