pure reset(state) { {...state, extra: 1} }
let r = reset({at: 1})
print ${r.extra}
