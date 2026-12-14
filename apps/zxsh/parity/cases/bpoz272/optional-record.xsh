let v = {x: 1}
let o = if true { v } else { null }
if let present = o { print $present.x }
