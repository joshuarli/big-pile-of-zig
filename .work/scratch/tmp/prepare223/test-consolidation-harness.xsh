err[check.type-mismatch]: type mismatch
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/dev/performance/consolidation_harness.xsh:151:5
      (sorted[middle - 1] + sorted[middle]).float() / 2.0
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ expected Int, found Float

err[zxsh.unsupported]: this method is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/dev/performance/consolidation_harness.xsh:496:28
      if let done = exited { done.status.usage()? } else { null }
                             ^^^^^^^^^^^^^^^^^^^ unsupported

err[check.irrefutable-pattern-condition]: pattern condition cannot fail; bind the subject with `let` instead
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/dev/performance/consolidation_harness.xsh:537:16
      cpu_ns: if let used = usage { used.user_ns + used.system_ns } else { null },
                 ^^^^^^^^^^^^^^^^ pattern condition cannot fail; bind the subject with `let` instead

err[check.field-access]: field access requires a record-like value
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/dev/performance/consolidation_harness.xsh:537:35
      cpu_ns: if let used = usage { used.user_ns + used.system_ns } else { null },
                                    ^^^^^^^^^^^^ field access requires a record-like value

err[check.field-access]: field access requires a record-like value
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/dev/performance/consolidation_harness.xsh:537:50
      cpu_ns: if let used = usage { used.user_ns + used.system_ns } else { null },
                                                   ^^^^^^^^^^^^^^ field access requires a record-like value

err[check.irrefutable-pattern-condition]: pattern condition cannot fail; bind the subject with `let` instead
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/dev/performance/consolidation_harness.xsh:539:30
      status_max_rss_bytes: if let used = usage { used.max_rss_bytes } else { null },
                               ^^^^^^^^^^^^^^^^ pattern condition cannot fail; bind the subject with `let` instead

err[check.field-access]: field access requires a record-like value
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/dev/performance/consolidation_harness.xsh:539:49
      status_max_rss_bytes: if let used = usage { used.max_rss_bytes } else { null },
                                                  ^^^^^^^^^^^^^^^^^^ field access requires a record-like value

err[check.spread-not-record]: spread must be a record
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/dev/performance/consolidation_harness.xsh:837:14
    current = {...current, method: described}
               ^^^^^^^^^^ spread must be a record

err[check.spread-not-record]: spread must be a record
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/dev/performance/consolidation_harness.xsh:1216:5
      ...report,
      ^^^^^^^^^ spread must be a record

err[check.spread-not-record]: spread must be a record
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/dev/performance/consolidation_harness.xsh:1271:19
          report = {...report, summary: described}
                    ^^^^^^^^^ spread must be a record

err[check.spread-not-record]: spread must be a record
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/dev/performance/consolidation_harness.xsh:1281:13
    report = {...report, complete: true}
              ^^^^^^^^^ spread must be a record
xsht check: 1 file in 0.05s (thread time by stage: discover 0.00s, load 0.00s, check 0.05s)
