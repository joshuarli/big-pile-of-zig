type Row = {value: Int}
let rows: List[Row] = [{value: 1}, {value: 2}]
for {value} in rows { print $value }
