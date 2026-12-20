##! Shared arithmetic.

## Doubles through a private helper.
export pure double(value: Int) -> Int { twice(value) }

pure twice(value: Int) -> Int { value * 2 }

## Applies the private helper as a value.
export pure quadruple(value: Int) -> Int {
  let step = twice
  step(step(value))
}

## Triples a value.
export pure triple(value: Int) -> Int { value * 3 }

## Halves a value.
export pure halve(value: Int) -> Int { value / 2 }

## A helper no importer reaches.
export pure unused() -> Int { 0 }

## The identity of multiplication.
export let unit = 1
