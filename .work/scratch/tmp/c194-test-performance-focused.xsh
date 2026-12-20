err[zxsh.unsupported]: a non-scalar error field is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/check.xsh:77:65
  export error DockerCleanupError = Failed(message: Str, failure: CleanupFailure)
                                                                  ^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a non-scalar error field is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/check.xsh:82:74
  export error DockerRunError = Timeout(message: Str, seconds: Int, notes: List[Str], cleanup_failure: CleanupFailure?) | Failed(message: Str, notes: List[Str…
                                                                           ^^^^^^^^^ unsupported

err[zxsh.unsupported]: a non-scalar error field is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/check.xsh:82:102
  …imeout(message: Str, seconds: Int, notes: List[Str], cleanup_failure: CleanupFailure?) | Failed(message: Str, notes: List[Str], cleanup_failure: CleanupFail…
                                                                         ^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a non-scalar error field is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/check.xsh:82:149
  …t(message: Str, seconds: Int, notes: List[Str], cleanup_failure: CleanupFailure?) | Failed(message: Str, notes: List[Str], cleanup_failure: CleanupFailure?)
                                                                                                                   ^^^^^^^^^ unsupported

err[zxsh.unsupported]: a non-scalar error field is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/check.xsh:82:177
  …t(message: Str, seconds: Int, notes: List[Str], cleanup_failure: CleanupFailure?) | Failed(message: Str, notes: List[Str], cleanup_failure: CleanupFailure?)
                                                                                                                                               ^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this match pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/check.xsh:514:5
      DockerRunError.Timeout {message, seconds, notes: earlier} => {
      ^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this match pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/check.xsh:517:5
      DockerRunError.Failed {message, notes: earlier} => DockerRunError.Failed(message:, notes: earlier + notes, cleanup_failure: failure)
      ^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a union of these types is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:27:24
  export type Counters = Union[Map[Int], Unavailable]
                         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a union of these types is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:108:16
  type Located = Union[Location, Unavailable]
                 ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a union of these types is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:47:24
  export type Identity = Union[CgroupIdentity, Unavailable]
                         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[check.type-mismatch]: type mismatch
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:539:11
            "memory_localevents" not in super_options
            ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ expected Record, found Bool

err[zxsh.unsupported]: calling a type alias is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:600:3
    CgroupSnapshot(
    ^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this match type pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:635:18
    let location = match located_path(proc_root, member) {
                   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this match type pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:668:33
    var memory_events: Counters = match memory_events_hierarchical {
                                  ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this match type pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:707:3
    match located_path(proc_root, member) {
    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: calling a type alias is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:755:3
    CgroupSnapshot(
    ^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this match type pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:782:17
    let initial = match before {
                  ^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this match type pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:786:15
    let final = match after {
                ^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this match type pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:805:3
    match values {
    ^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this match type pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:855:26
    let initial_identity = match before.identity {
                           ^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this match type pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:861:24
    let final_identity = match after.identity {
                         ^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this match type pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:891:26
    let events: Counters = match memory_events_hierarchical {
                           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:916:7
        pressure[name] = delta(initial, final, f"{name}.pressure")?
        ^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: calling a type alias is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/resources.xsh:967:3
    CaseResources(
    ^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this Result error type is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/tokei_case.xsh:869:61
  export pure parse_arguments(argv: List[Str]) -> Result[Str, Refusal] {
                                                              ^^^^^^^ unsupported

err[zxsh.unsupported]: an inferred return type is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/tokei_case.xsh:475:73
      if let leases.QuarantineError.IdentityChanged {message} = failure { return Err(invalid(message)) }
                                                                          ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: an inferred return type is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/tokei_case.xsh:476:5
      return Err(failure)
      ^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `Err` with this failure payload is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/tokei_case.xsh:877:16
          return Err(
                 ^^^^ unsupported

err[zxsh.unsupported]: `Err` with this failure payload is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/tokei_case.xsh:892:20
              return Err(
                     ^^^^ unsupported

err[zxsh.unsupported]: `Err` with this failure payload is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/tokei_case.xsh:908:12
      return Err(Refusal(2, f"{usage_text}\ntokei_scenario.xsh: error: the following arguments are required: --config\n"))
             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `Err` with this failure payload is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/tokei_case.xsh:911:12
      return Err(Refusal(2, f"{usage_text}\ntokei_scenario.xsh: error: unrecognized arguments: {extra.join(" ")}\n"))
             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[check.fallback-block-result]: error fallback block requires a Result value
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/tokei_case.xsh:920:21
    let config_path = parse_arguments(argv) ?? { |refused|
                      ^^^^^^^^^^^^^^^^^^^^^ error fallback block requires a Result value

err[check.spread-not-record]: spread must be a record
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/workloads.xsh:620:5
      ...FRESH_SOURCE_ENVIRONMENT,
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^ spread must be a record

err[zxsh.unsupported]: a proc call in a try block is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/workloads.xsh:818:24
        let rss_sorted = ints(rows, "max_rss_bytes") |> sort
                         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a proc call in a try block is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/workloads.xsh:819:24
        let cpu_sorted = cpus |> sort
                         ^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a proc call in a try block is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/workloads.xsh:820:25
        let wall_sorted = walls |> sort
                          ^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a proc call in a try block is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/workloads.xsh:821:27
        let useful_sorted = useful |> sort
                            ^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this Result error type is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:755:65
  export pure parse_arguments(argv: List[Str]) -> Result[Request, Refusal] {
                                                                  ^^^^^^^ unsupported

err[zxsh.unsupported]: `Err` with this failure payload is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:770:16
          return Err(Refusal(0, help_text()))
                 ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `Err` with this failure payload is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:782:18
            return Err(refused(f"argument -h/--help: ignored explicit argument '{word.byte_slice(at + 1)}'"))
                   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `Err` with this failure payload is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:785:16
          return Err(Refusal(0, help_text()))
                 ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `Err` with this failure payload is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:794:14
        return Err(refused(f"ambiguous option: {word} could match {options.join(", ")}")) when options.len() > 1
               ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `Err` with this failure payload is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:804:45
        guard let given = value else { return Err(refused(f"argument {option}: expected one argument")) }
                                              ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `Err` with this failure payload is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:808:18
            return Err(refused(f"argument --case: invalid choice: '{given}' (choose from {choices})"))
                   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `Err` with this failure payload is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:821:10
    return Err(refused(f"the following arguments are required: {missing.join(", ")}")) when ! missing.is_empty()
           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `Err` with this failure payload is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:822:10
    return Err(refused(f"unrecognized arguments: {extra.join(" ")}")) when ! extra.is_empty()
           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this match pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:854:5
      check.DockerRunError.Timeout {message, notes, ..} => [message, @[f"Detail: {note}" for note in notes]].join("\n")
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[check.unresolved-name]: unresolved name `message`
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:854:59
      check.DockerRunError.Timeout {message, notes, ..} => [message, @[f"Detail: {note}" for note in notes]].join("\n")
                                                            ^^^^^^^ unresolved name

err[check.unresolved-name]: unresolved name `notes`
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:854:100
      check.DockerRunError.Timeout {message, notes, ..} => [message, @[f"Detail: {note}" for note in notes]].join("\n")
                                                                                                     ^^^^^ unresolved name

err[zxsh.unsupported]: this match pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:855:5
      check.DockerRunError.Failed {message, notes, ..} => [message, @[f"Detail: {note}" for note in notes]].join("\n")
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[check.unresolved-name]: unresolved name `message`
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:855:58
      check.DockerRunError.Failed {message, notes, ..} => [message, @[f"Detail: {note}" for note in notes]].join("\n")
                                                           ^^^^^^^ unresolved name

err[check.unresolved-name]: unresolved name `notes`
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:855:99
      check.DockerRunError.Failed {message, notes, ..} => [message, @[f"Detail: {note}" for note in notes]].join("\n")
                                                                                                    ^^^^^ unresolved name

err[check.fallback-block-result]: error fallback block requires a Result value
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/performance/focused_case.xsh:866:17
    let request = parse_arguments(argv) ?? { |refusal|
                  ^^^^^^^^^^^^^^^^^^^^^ error fallback block requires a Result value

err[zxsh.unsupported]: this error match pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/dev/tests/test-performance-focused.xsh:822:9
      Err(check.DockerCleanupError.Failed {message}) => assert "unresolved" in message, message
          ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported
xsht check: 1 file in 0.21s (thread time by stage: discover 0.00s, load 0.00s, check 0.21s)
