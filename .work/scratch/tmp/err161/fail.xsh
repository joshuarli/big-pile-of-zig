let error = 42
let r = error.fail("abc")
print (r is Err(_))
