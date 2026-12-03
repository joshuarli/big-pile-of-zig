let x = collect { yield @[]; yield [1]; yield @[[]] }
print ${x.len()}
