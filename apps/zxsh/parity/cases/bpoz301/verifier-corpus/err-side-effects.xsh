proc fail() -> Error { print "first"; error.failure("x") }
let a = Err(fail()) ?? { |problem| print "second"; problem.message }
print $a
