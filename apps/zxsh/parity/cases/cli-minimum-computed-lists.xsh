proc fallback() -> List[Int] { print "DEFAULT"; [2, 0] }
cli main(numbers: List[Int] = fallback()) with {parameters: {numbers: {form: "--numbers N", min: 1}}} { print "BODY" }
