proc data(log: Path) [fs, error] -> Str {
  log.write(log.read_text()? + "-data")
  "body"
}
proc mode(log: Path) [fs, error] -> Int {
  log.write(log.read_text()? + "-mode")
  0o640
}
let log = p"write-mode.log"
log.write("")
let file = p"write-mode.out"
file.write(mode: mode(log), data: data(log))?
print (log.read_text()?)
