type Row = {name: Str}
pure caught(value) { try { value?.name } }
let source: {name: Str?}? = {name: null}
print ${caught(source)}
