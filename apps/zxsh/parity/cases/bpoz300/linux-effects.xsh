proc attrs(target: Path) [fs, error] -> Result[Int] {
  return Ok(linux.file_project(target)?)
}
proc sample() [process, error] -> Result[Int] {
  return Ok(linux.sample()?.uptime_ms)
}
print "${attrs(p"/")?}"
