let present: Path? = p"opt/ional"
let absent: Path? = null
assert (present ?? "fall/back") == p"opt/ional"
assert (absent ?? "fall/back") == p"fall/back"
