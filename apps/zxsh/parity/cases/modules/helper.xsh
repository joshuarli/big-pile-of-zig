##! Helpers for the module witnesses.

## The greeting.
export const GREETING = "hi"
let counter = 3
## One more than the private counter, initialized before the importer runs.
export let ready = counter + 1
## Doubles.
export pure double(n: Int) -> Int { n * 2 }
## Prints a greeting.
export proc shout(word: Str) {
  print f"{GREETING} {word} {ready}"
}
proc hidden() { print "hidden" }
## Fails an assertion inside the module.
export proc boom() {
  assert ready == 99
}
