let result = cd (p".") { 7 }
print ${result is Ok(_)} ${result?}
let value = cd (p".") { 8 }?
print $value
