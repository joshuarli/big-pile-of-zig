pure unit_value() -> Unit {}
proc unit_target() { unit_value() }
proc unit_default(value = unit_target()?) -> Unit { value }
unit_default()
print "done"
