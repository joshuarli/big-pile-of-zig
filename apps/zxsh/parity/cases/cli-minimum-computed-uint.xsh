proc fallback() -> UInt { print "DEFAULT"; 0 }
cli main(number: UInt = fallback()) with {parameters: {number: {min: 1}}} { print "BODY" }
