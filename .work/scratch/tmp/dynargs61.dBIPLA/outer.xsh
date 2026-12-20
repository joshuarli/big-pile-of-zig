##! Forward calls.
type Reader = module { export proc last() -> Str }
## Read the entry arguments from a second module.
export proc next() -> Str {
  let inner = module.load(p"reader.xsh")?.require(Reader)?
  inner.last()
}
