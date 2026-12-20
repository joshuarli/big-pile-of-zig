use kinds as k
let value = k.Tree(3)
enum Local { Tree(Int) }
if let Tree(v) = value { print $v }
