enum Level { Info, Warn, Fault(Str) }
let level: Level = Warn
let label = match level {
  Info => "info"
  .Fault(reason) => reason
  else => "other"
}
