on INT [io, process] { print "hook"; exit 130 }
let child = spawn run sh -c "trap 'echo forwarded; exit 0' INT; touch ready; while :; do :; done" ?
while !p"ready".exists() { time.sleep(5ms) }
process.kill(process.current_pid()?, "INT")?
