const seed = {item: 3, list: [1, 2]}
const record = {left: seed, right: seed}
var changed = record
changed.left.item = 8
print ${record.left.item} ${changed.left.item} ${changed.right.item} ${changed.left.list[1]}
