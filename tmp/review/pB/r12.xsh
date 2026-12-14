type Row = {value: Int}
stream rows() [io, error] -> Stream[Row] { yield {value: 1} }
for {nope} in rows() { print $nope }
