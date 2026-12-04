type Row = {value: Int}
pure get() -> Result[Row] { Ok({value: 3}) }
print "unreached"
guard let {missing} = get() else { exit 1 }
