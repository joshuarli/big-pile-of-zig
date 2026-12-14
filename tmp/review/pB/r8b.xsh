type Row = {value: Int}
pure get(f: Bool) -> Result[Row] { if f { Ok({value: 3}) } else { Err("no") } }
print "x"
