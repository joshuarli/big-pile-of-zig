type Row = {value: Int}
let left: List[Row] = [{value: 1}]
let right: List[Row] = [{value: 2}]
let combined = left.extend(right).extend(left)
print combined.len()
