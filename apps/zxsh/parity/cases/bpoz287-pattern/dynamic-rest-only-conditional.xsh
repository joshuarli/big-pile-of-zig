let value = json.decode("7")?
if let [..] = value { assert false } else { print "ok" }
