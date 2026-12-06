assert 42 is 42 == true
assert 42 is 43 == false
assert ! (42 is 43) == true
assert b"payload" is b"payload" == true
assert ! (b"payload" is b"other")
assert 3.5 is 3.5 == true
let optional: Int? = null
assert optional is null == true
let present: Int? = 4
assert ! (present is null)
assert present is 4
assert ((42 is 42 and 43 is 43) or 44 is 0) == true
let offset = -2.5
assert offset is -2.5
let n = -3
assert n is -3 and ! (n is 3)
let word = "abc"
assert word is "abc"
assert ! (word is "abd")
let flag = true
assert flag is true and ! (flag is false)
let r = {a: {b: 1}}
let typed = {
  r.a.b is 1
}
assert typed
print "done"
