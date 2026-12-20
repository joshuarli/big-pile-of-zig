use kinds as k
let value = k.Tree(3)
if let .Tree(n) = value { print $n }
