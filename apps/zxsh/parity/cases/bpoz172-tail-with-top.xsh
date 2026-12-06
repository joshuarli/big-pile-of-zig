let root = fs.open_root(p".")?
let result = with held = root { 7 }
print ${result is Ok(_)} ${result?}
let second = fs.open_root(p".")?
let value = with held = second { 8 }?
print $value
