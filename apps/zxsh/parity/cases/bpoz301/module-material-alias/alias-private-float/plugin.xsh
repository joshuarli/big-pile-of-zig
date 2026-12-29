##! Module fixture.
let number: Float=1.25
let copy=number
## Reads a captured scalar.
export pure value()->Float { copy }
