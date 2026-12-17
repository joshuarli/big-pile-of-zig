let present: Path? = p"/"
let missing: Path? = null
assert present?.name() == ""
assert missing?.name() == null
assert (present?.is_dir() ?? Ok(false))?
assert ! (missing?.is_dir() ?? Ok(false))?
assert (present?.exists() ?? Ok(false))?
assert ! (missing?.exists() ?? Ok(false))?
print "ok"
