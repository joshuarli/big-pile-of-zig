let record: Record = {name: "worker", port: "42"}
for format in ["json", "csv"] {
  let value: Any = if format == "csv" { [record] } else { record }
  print f"{format}: {codec.decode(format, codec.encode(format, value)?)? == value}"
}
