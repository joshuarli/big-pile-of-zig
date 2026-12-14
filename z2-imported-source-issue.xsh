use lib.sys_source as src
use lib.system_report as report
pure source_error(source) {
  src.issue("meminfo", source.observation.state, source.error_kind, source.errno)
}
let issue = source_error({observation: {state: report.ReadFailure}, error_kind: "read_failed", errno: 5})
assert issue.field == "meminfo"
assert issue.state == report.ReadFailure
assert issue.error_kind == "read_failed"
assert issue.errno == 5
assert issue.detail.state == report.ReadFailure
