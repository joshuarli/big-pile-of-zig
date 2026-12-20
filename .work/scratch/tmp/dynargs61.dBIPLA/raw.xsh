type Outer = module { export proc next() -> Str }
proc main(...argv: List[Bytes]) {
  let outer = module.load(p"outer.xsh")?.require(Outer)?
  print (outer.next())
}
