type PingResult = {host: Str, avg: Str, ok: Bool}
let hosts = ["a", "bb"]
let results: List[PingResult] = hosts
  |> par-map { |host|
    let out = try run.text "sh" "-c" "exit 1"
    var result: PingResult = PingResult(host:, avg: "--", ok: false)
    if let Ok(output) = out {
      result = {host: host, avg: output, ok: true}
    } else {
      result = {host: host, avg: "err", ok: false}
    }
    result
  }
print ${results[0].avg} ${results.len()}
