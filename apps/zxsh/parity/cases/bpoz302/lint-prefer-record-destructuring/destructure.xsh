# 源
let config = {root: "src", build: {jobs: 3, target: "native"}}
let root = config.root
let jobs = config.build.jobs
let target_name = config.build.target
print $root $jobs $target_name
