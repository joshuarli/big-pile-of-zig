let values = [[1,2],[3]]
let selected = match values { [[first,..tail] as inner, [last]] => { assert inner == [1,2]; assert tail == [2]; first+last }, else => 0 }
assert selected == 4
print "ok"
