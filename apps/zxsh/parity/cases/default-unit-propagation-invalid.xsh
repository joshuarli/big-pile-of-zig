pure unit_target() -> Unit {}
proc unit_default(value = unit_target()?) -> Unit { value }
unit_default()
