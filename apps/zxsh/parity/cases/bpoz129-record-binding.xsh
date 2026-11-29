let {first: renamed, nested: {value, ..}, ..} = {first: 3, nested: {value: 4, other: 5}, ignored: 6}
assert renamed == 3
assert value == 4
let {renamed: _, value: another} = {renamed: 9, value: 7}
assert another == 7
let outer = {x: 1, y: 2}
if true {
  let {x: outer,
       y: n, ..} = outer
  assert outer == 1
  assert n == 2
}
