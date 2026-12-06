let a = time.to_calendar(0, utc: 1)?
let b = time.to_calendar("0")?
let c = time.to_calendar(0, zone: true)?
pure year(epoch: Int) -> Int {
  time.to_calendar(epoch)?.year
}
