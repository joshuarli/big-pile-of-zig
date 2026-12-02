let config = {workers: 4}
let indexed: Int = config["work" + "ers"]
let fetched: Int = config.get("work" + "ers")?
print $indexed $fetched
