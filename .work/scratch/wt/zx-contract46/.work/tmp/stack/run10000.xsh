type Peer = module { export proc bounce(depth: Int) [fs, error] -> Result[Int, Error] }
let child = module.load(p"bounce.xsh")?.require(Peer)?
print child.bounce(10000)?
