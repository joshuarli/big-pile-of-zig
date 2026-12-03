let raw: Any = "not null"
test.error_kind(raw.require(Null), "schema")
