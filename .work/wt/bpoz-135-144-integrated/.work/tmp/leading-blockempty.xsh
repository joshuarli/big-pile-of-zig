let xs = collect { yield @(if true { [] } else { [] }); yield 3 }
print ${xs[0]}
