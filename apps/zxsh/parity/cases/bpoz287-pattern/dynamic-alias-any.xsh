let value = json.decode("[7]")?
if let [count is Int] as original = value { let typed: Any = original; assert typed is [_ is Int]; assert count == 7 } else { assert false }
print "ok"
