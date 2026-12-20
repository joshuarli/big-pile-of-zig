##! A recursive peer.
type Peer = module { export proc bounce(depth: Int) [fs, error] -> Result[Int, Error] }
## Counts responses.
export proc bounce(depth: Int) [fs, error] -> Result[Int, Error] {
  if depth == 0 { return Ok(0) }
  let peer = module.load(p"bounce.xsh")?.require(Peer)?
  peer.bounce(depth - 1)? + 1
}
