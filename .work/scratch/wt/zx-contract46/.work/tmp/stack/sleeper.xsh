##! Sleeps in a nested call.
type Api = module { export proc pause(depth: Int) [time, fs, error] -> Result[Int, Error] }
## Sleeps before returning.
export proc pause(depth: Int) [time, fs, error] -> Result[Int, Error] {
  if depth == 0 { time.sleep(300ms); return Ok(1) }
  let child = module.load(p"sleeper.xsh")?.require(Api)?
  child.pause(depth - 1)?
}
