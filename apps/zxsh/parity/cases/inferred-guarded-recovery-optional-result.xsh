type Row = {name: Str}
pure caught(value) { try { value?.name } }
let source: Result[Row?, Str] = Ok(null)
let rejected = caught(source)
