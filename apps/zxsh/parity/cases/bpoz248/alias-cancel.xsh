# Origin: BPOZ-248, XSH 2c92eebef net_job.rs: canceling an alias consumes the job its other names refer to.
let job = net.start({method: "GET", url: "http://127.0.0.1:1/"})?
let alias = job
alias.cancel()
print (job.wait() is Err(_))
print (json.encode(1) is Ok(_))
