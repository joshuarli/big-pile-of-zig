let absent = e"BPOZ_MISSING_ENV_LITERAL"
test.error_kind(absent, "env-missing")
assert e"PATH"? == env.get("PATH")?
