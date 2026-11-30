type Pair = {left: Str?, right: Int}
var pair: Pair = {left: "ready", right: 1}
let available = pair.left != null
pair.left = null
guard available else { exit 1 }
let value: Str = pair.left
