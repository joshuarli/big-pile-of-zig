let groups = [[1]].extend([[2]]).extend([[3]])
var values = [1]
values = values.extend([2])
let nested = groups.push([4])
print groups.len() nested.len()
