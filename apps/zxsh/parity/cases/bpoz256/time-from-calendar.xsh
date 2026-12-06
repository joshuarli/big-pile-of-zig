print ${time.from_calendar(1970, 1, 1, utc: true)?}
print ${time.from_calendar(2024, 2, 29, 12, 30, 45, utc: true)?}
print ${time.from_calendar(2000, 1, 1, hour: 23, minute: 59, second: 59, utc: true)?}
let early = time.from_calendar(1677, 9, 22, utc: true) ?? -1
print $early
for args in [[2023, 2, 29], [2024, 13, 1], [2024, 0, 1], [2024, 4, 31], [2024, 1, 32], [2024, 1, 0]] {
  match time.from_calendar(args[0], args[1], args[2], utc: true) {
    Ok(ns) => print f"ok {ns}"
    Err(failure) => print f"failed: {failure.message}"
  }
}
for hms in [[24, 0, 0], [0, 60, 0], [0, 0, 60], [-1, 0, 0]] {
  match time.from_calendar(2024, 1, 1, hms[0], hms[1], hms[2], utc: true) {
    Ok(ns) => print f"ok {ns}"
    Err(failure) => print f"failed: {failure.message}"
  }
}
match time.from_calendar(3000000000, 1, 1, utc: true) {
  Ok(ns) => print f"ok {ns}"
  Err(failure) => print f"failed: {failure.message}"
}
match time.from_calendar(2300, 1, 1, utc: true) {
  Ok(ns) => print f"ok {ns}"
  Err(failure) => print f"failed: {failure.message}"
}
match time.from_calendar(2023, 2, 29, utc: true, normalize: true) {
  Ok(ns) => print f"ok {ns}"
  Err(failure) => print f"failed: {failure.message}"
}
let local = time.from_calendar(2024, 6, 1, 8, 0, 0)?
let back = time.to_calendar(local)?
print f"{back.year}-{back.month}-{back.day} {back.hour}:{back.minute}:{back.second}"
let explicit = time.from_calendar(2024, 6, 1, 8, 0, 0, utc: false, normalize: false)?
print ${local == explicit}
let failed = time.from_calendar(2023, 2, 29, utc: true)?
