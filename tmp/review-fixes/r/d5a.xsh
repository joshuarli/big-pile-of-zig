pure reset(state) { {...state, at: "s"} }
let r = reset({at: 1, n: 2})
print ${r.at}
