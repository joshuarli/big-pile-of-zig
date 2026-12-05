let result = env ({BPOZ172_TEST: "yes"}) { 7 }
print ${result is Ok(_)} ${result?}
let value = env ({BPOZ172_TEST: "yes"}) { 8 }?
print $value
