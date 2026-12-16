let config = {root: "src", build: {jobs: 3, target: "native"}}
let {root, build: {
  jobs, # worker count
  target: target_name, ..
}, ..} = config
print $root $jobs $target_name
