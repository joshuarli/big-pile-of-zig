assert 8.0.log(2.0).floor()? == 3
let negative = -1.25
assert negative.floor()? == -2
assert 4.0.log(base: 2.0) == 2.0
assert 0.0.log(2.0).floor() is Err(_)
assert 9223372036854775808.0.floor() is Err(_)
