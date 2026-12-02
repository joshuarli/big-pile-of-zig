type Plain = {family: Int, mark: Int}
pure bound(item) -> Bool { item.family != null and (item.mark ?? -1) == 1 }
let plain: Plain = {family: 1, mark: 1}
let rejected = bound(plain)
