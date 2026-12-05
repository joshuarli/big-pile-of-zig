let result = tempdir dir { 7 }
print ${result is Ok(_)} ${result?}
let value = tempdir dir { 8 }?
print $value
