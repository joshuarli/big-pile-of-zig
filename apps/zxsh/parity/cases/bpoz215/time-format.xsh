assert time.format(-1, "%Y-%m-%d %H:%M:%S.%N %z", utc: true)? == "1969-12-31 23:59:59.999999999 +0000"
assert time.format(999999999, "%s %3N %:z", utc: true)? == "0 999 +00:00"
assert time.format(0, "\0") is Err(_)
