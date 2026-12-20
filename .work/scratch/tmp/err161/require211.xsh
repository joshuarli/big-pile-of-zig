use schema211 as data
pure fixture() -> Record { {id: 1} }
let x = fixture().require(data.Row)?
assert x.id == 1
