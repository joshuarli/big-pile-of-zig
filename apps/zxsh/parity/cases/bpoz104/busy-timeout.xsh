let first = sqlite.open(p"lock.sqlite")?
let _ = first.execute("CREATE TABLE item (value INTEGER)")?
let second = sqlite.open(p"lock.sqlite", busy_timeout: 0ms)?
first.begin(mode: .Immediate)
let blocked = second.begin(mode: .Immediate)
if let Err(e) = blocked { print $e.message }
first.rollback()
second.begin(mode: .Immediate)
let _ = second.execute("INSERT INTO item VALUES (9)")?
second.commit()
first.begin(mode: .Exclusive)
let _ = second.execute("INSERT INTO item VALUES (10)")?
