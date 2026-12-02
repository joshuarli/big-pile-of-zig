pure show(value) { f"{value}" }
pure wrapped(value) { show(value) }
pure field_text(row) { f"{row.field}" }
pure guarded(value) { if value == null { "" } else { f"{value}" } }
proc echo(value) [io] { print $value }
assert wrapped(2) == "2"
assert wrapped(false) == "false"
assert field_text({field: "visible", extra: 1}) == "visible"
let present: Str? = "guarded"
assert guarded(present) == "guarded"
assert guarded(null) == ""
echo("printed")
print "formatted"
