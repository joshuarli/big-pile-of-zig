type Row = {v: Int}
type Wide = {v: Int, extra: Str, tail: Bool}
type Return = module { export pure row() -> Result[Row, Error] }
type Read = module { export pure read(r: Row) -> Int }
type ReadWide = module { export pure read(r: Wide) -> Int }
let c = module.load(p"child216.xsh")?
print (c.require(Return) is Ok(_))
print (c.require(Read) is Ok(_))
print (c.require(ReadWide) is Ok(_))
type Other = {v: Str}
type Bad = module { export pure row() -> Result[Other, Error] }
type BadRead = module { export pure read(r: Other) -> Int }
print (c.require(Bad) is Ok(_))
print (c.require(BadRead) is Ok(_))
print c.require(Read)?.read({v: 2})
