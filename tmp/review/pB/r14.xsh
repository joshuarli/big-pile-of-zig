stream rows() [io, error] -> Stream[Record] { yield {value: 2} ; yield {other: 1} }
for {value, ..} in rows() { print $value }
