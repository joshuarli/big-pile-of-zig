use xfer
type D2 = xfer.Def
type R2 = xfer.Req
type JobHolder = {job: NetJob?}
let e: D2 = D2(url: "z")
print (e.retries)
let r = R2(url: "q", timeout: 3)
print (r.timeout ?? 0)
let f = R2("p", null)
print (f.url)
var holder: JobHolder = JobHolder(null)
print (holder.job == null)
