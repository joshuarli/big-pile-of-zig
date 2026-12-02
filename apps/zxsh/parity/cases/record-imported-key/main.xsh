use keys as keys
let config = {workers: 4}
let fetched: Int = config.get(keys.workers)?
let indexed: Int = config[keys.workers]
print $fetched $indexed
