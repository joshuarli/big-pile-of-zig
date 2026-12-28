var items: List[Any] = []
items += if true { [2,3] } else { [4] }
assert items.len()==2
print "ok"
