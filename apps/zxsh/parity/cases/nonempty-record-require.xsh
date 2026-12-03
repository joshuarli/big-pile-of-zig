type Holder = {items: NonEmpty[Int]}
let items: List[Int] = []
let raw: Any = {items: items}
let result = raw.require(Holder)
match result { Ok(_) => print "wrong"; Err(_) => print "rejected" }
let good: Any = {items: [1]}
let wrong: Any = {items: ["wrong"]}
let accepted = good.require(Holder)
let bad_item = wrong.require(Holder)
match accepted { Ok(_) => print "accepted"; Err(_) => print "wrong" }
match bad_item { Ok(_) => print "wrong"; Err(_) => print "item" }
