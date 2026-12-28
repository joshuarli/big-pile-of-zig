proc payload() -> Error { print "payload"; error.failure("x") }
let a = Err(payload()) ?? { |problem| print ${problem.message}; assert false; 7 }
print $a
