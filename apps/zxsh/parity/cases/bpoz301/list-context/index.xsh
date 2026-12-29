var rows: List[List[UInt]] = [[1]]
rows[0] += if true { [2,3] } else { [4] }
let expected: List[UInt] = [1,2,3]
assert rows[0] == expected
print "ok"
