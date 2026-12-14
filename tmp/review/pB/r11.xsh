type Row = {value: Int}
stream rows() [io, error] -> Stream[Row] { yield {value: 1}; yield {value: 2} }
for {value: v} in rows() { print $v }
