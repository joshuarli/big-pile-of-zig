type Row = {value: Int}
pure get(f: Bool) -> Result[Row] { if f { Ok({value: 3}) } else { Err("no") } }
proc show(f: Bool) [io] { guard let {value} = get(f) else { print "fail"; return }; print $value }
show(true)
show(false)
