##! Module fixture.
let raw=b"abc"
let copy=raw
## Reads a captured scalar.
export pure value()->Bytes { copy }
