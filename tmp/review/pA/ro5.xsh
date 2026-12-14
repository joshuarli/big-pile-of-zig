pure reset(state) { {...state, at: 0} }
print ${reset({at: 5, b: "q"}).b}
