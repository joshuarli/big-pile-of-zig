type Row = {value: Int, inner: {a: Int}}
pure get(f: Bool) -> Result[Row] { if f { Ok({value: 3, inner: {a: 1}}) } else { Err("no") } }
proc show(f: Bool) [io] { guard let {inner: {a: 1}, value} = get(f) else { print "fail"; return }; print $value }
show(true)
