var current = [1,2]
var total = 0
while let [head, ..tail] as values = current { assert values.len() == tail.len()+1; total += head; current = tail }
assert total == 3
print "ok"
