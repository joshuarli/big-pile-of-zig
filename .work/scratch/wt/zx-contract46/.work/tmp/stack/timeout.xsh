type Api = module { export proc pause(depth: Int) [time, fs, error] -> Result[Int, Error] }
let child = module.load(p"sleeper.xsh")?.require(Api)?
let outcome = within 50ms {
  child.pause(3)?
}
print (outcome is Err(_))
print "alive"
