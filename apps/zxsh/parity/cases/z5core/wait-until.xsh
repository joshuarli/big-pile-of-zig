var n = 0
wait until { n += 1; n >= 3 } within 2s every 10ms
print $n
var m = 0
wait until { m += 1; m > 3 } within 1s backoff 1ms..4ms
print $m
let quick = 20ms
var k = 0
let slow: Result[Unit] = try { wait until { k += 1; k > 1 } within quick }
print "${k} ${slow is Err(_)}"
let r: Result[Unit] = try { wait until false within 30ms every 5ms }
match r {
  Ok(_) => { print "ok" }
  Err(e) => { print (e.message) }
}
