let raw = json.decode("null")?
assert raw.require(Int?)? == null
let number = json.decode("7")?
assert number.require(Int?)? == 7
let nested = json.decode("[1,null,3]")?
let checked = nested.require(List[Int?])?
assert checked[1] == null
let wrong = json.decode("false")?
if let Err(failure) = wrong.require(Int?) { print $failure.message } else { assert false }
