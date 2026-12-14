type Row = {value: Int}
pure get() -> Row? { null }
proc show() [io] { guard let {value} = get() else { print "none"; return }; print $value }
show()
