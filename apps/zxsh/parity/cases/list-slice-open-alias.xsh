var data = [1, 2, 3]
var selected = data[1..]
selected += [9]
assert data == [1, 2, 3]
data += [8]
assert selected == [2, 3, 9]
print "ok"
