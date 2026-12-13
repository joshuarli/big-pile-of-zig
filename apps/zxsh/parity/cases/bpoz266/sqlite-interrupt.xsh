let db = sqlite.memory()?
run sh -c r"(sleep 0.4; kill -TERM $PPID) > /dev/null 2>&1 &"
let _ = db.query("WITH RECURSIVE n(x) AS (VALUES(0) UNION ALL SELECT x + 1 FROM n WHERE x < 1000000000) SELECT sum(x) FROM n")?
print "unreached"
