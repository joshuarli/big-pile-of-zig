proc fallback() -> List[UInt] { print "DEFAULT"; [2, 0] }
cli main(numbers: List[UInt] = fallback()) with {parameters: {numbers: {form: "--numbers N", min: 1}}} { print "BODY" }
