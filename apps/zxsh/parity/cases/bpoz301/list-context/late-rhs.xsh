proc note(n: Int) [io] -> Int { print $n; n }
var row: List[UInt] = [1]
row += if true { [note(-1), note(2)] } else { [3] }
print "unreachable"
