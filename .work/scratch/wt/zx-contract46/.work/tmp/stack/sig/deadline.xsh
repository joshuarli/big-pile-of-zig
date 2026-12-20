type Api = module { export proc pause() [time, error] -> Result[Int, Error] }
let child = module.load(p"sleeper.xsh")?.require(Api)?
let outcome = within 20ms { child.pause() }
print (outcome is Err(_))
print "alive"
