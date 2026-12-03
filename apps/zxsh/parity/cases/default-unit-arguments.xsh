proc source() [io] { print "source" }
proc accept(value = source()?) -> Unit { value }
accept()
accept(source()?)
accept(value: source()?)
print "done"
