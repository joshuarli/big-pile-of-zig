let same = 1
test same {}
test other {}
let {other} = {other: 2}
use helper as third
test third {}
test twice {}
test twice {}
