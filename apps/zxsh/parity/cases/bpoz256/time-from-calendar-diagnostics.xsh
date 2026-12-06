let a = time.from_calendar(2024, 1)
let b = time.from_calendar("2024", 1, 1)
let c = time.from_calendar(2024, 1, 1, utc: 1)
let d = time.from_calendar(2024, 1, 1, zone: "UTC")
pure p() -> Int { time.from_calendar(2024, 1, 1) ?? 0 }
