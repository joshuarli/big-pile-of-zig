type Pair[T] = {left: T?, right: T}
let x = Pair(left: null, right: 5)
print ${x.left ?? 0} $x.right
