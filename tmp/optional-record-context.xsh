type Input = {x: Str?}
let absent: Input? = {x: null}
let present: Input? = {x: "hi"}
if let value = absent { assert value.x == null } else { assert false }
if let value = present { assert value.x == "hi" } else { assert false }
