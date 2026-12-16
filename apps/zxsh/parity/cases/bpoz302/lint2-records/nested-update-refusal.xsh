var base = {a: {b: 1}}
let after = {...base, a: {...base.a, b: 3}}
let fixed = {a: {b: 1}}
let commented = {...fixed, a: {...fixed.a, b: 3 # worker count
}}
let added = {...fixed, a: {...fixed.a, new: 3}}
print $after.a.b $commented.a.b $added.a.new
