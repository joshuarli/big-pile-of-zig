type R = {x: Int}
var a: R? = {x: 1}
if a != null { a.x = 2; print $a.x }
