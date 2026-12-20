err[parse.module-load]: failed to load module
  rule.xsh:9:1
  use binary_notes
  ^^^^^^^^^^^^^^^^ `binary_notes.xsh` has parse errors

err[parse.module-load]: failed to load module
  rule.xsh:11:1
  use build_release
  ^^^^^^^^^^^^^^^^^ `build_release.xsh` has parse errors

err[parse.module-load]: failed to load module
  rule.xsh:21:1
  use network_isolation
  ^^^^^^^^^^^^^^^^^^^^^ `network_isolation.xsh` has parse errors

err[parse.module-load]: failed to load module
  rule.xsh:25:1
  use pytest_parallel
  ^^^^^^^^^^^^^^^^^^^ `pytest_parallel.xsh` has parse errors

err[parse.module-load]: failed to load module
  build_release.xsh:3:1
  use binary_notes
  ^^^^^^^^^^^^^^^^ `binary_notes.xsh` has parse errors

err[parse.module-load]: failed to load module
  python_standard.xsh:7:1
  use python_ci
  ^^^^^^^^^^^^^ `python_ci.xsh` has parse errors

err[parse.module-load]: failed to load module
  python_standard.xsh:8:1
  use python_lock
  ^^^^^^^^^^^^^^^ `python_lock.xsh` has parse errors

err[parse.module-load]: failed to load module
  registry_plan.xsh:6:1
  use python_lock
  ^^^^^^^^^^^^^^^ `python_lock.xsh` has parse errors

err[parse.module-load]: failed to load module
  musl_pins.xsh:4:1
  use musl
  ^^^^^^^^ `musl.xsh` has parse errors

err[check.regex-literal]: invalid regex literal: look-around is not supported
  binary_notes.xsh:136:22
            let flag = rx"(?u)(?<!\S)--prerelease\b"
                       ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ invalid regular expression

err[check.regex-literal]: invalid regex literal: look-around is not supported
  build_release.xsh:82:10
      if ! rx"(?u)(?<!\S)--prerelease\b".matches(command) { messages += ["gh release create must pass --prerelease"] }
           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ invalid regular expression

err[check.regex-literal]: invalid regex literal: look-around is not supported
  build_release.xsh:84:10
      if ! rx"""(?u)--target\s+["']?(?:\$\{?GITHUB_SHA\}?|\$\{\{\s*github\.sha\s*\}\})["']?(?=\s|$)""".matches(command) { messages += [r"""gh release create m…
           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ invalid regular expression

err[check.regex-literal]: invalid regex literal: look-around is not supported
  network_isolation.xsh:295:14
    let rule = rx"(?u)^([^:=#\s][^:=#]*?)\s*(::?)(?!=)(.*)$"
               ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ invalid regular expression

err[check.regex-literal]: invalid regex literal: look-around is not supported
  pytest_parallel.xsh:194:16
    let target = rx"(?u)^([A-Za-z0-9_./%-][^:]*?)\s*:(?!/=)([^=]*)$"
                 ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ invalid regular expression

err[check.regex-literal]: invalid regex literal: look-around is not supported
  python_ci.xsh:59:17
    let pattern = rx"(?u)(?<![0-9.])3\.[0-9]+(?:\.[0-9]+)?(?![0-9.])"
                  ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ invalid regular expression

err[check.regex-literal]: invalid regex literal: backreferences are not supported
  python_ci.xsh:65:17
    let pattern = rx"""^[ \t]*(['"]?)(3\.[0-9]+(?:\.[0-9]+)?)(\1)[ \t]*\z"""
                  ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ invalid regular expression

err[parse.expected-expression]: expected expression
  python_lock.xsh:30:7
    Ok(())
        ^ expected expression

err[parse.expected-terminator]: expected statement terminator
  python_lock.xsh:64:66
    fail f"temporary path is not a regular directory: {directory}" if (directory.is_symlink() ?? false) or !(directory.is_dir() ?? false)
                                                                   ^^ expected statement terminator

err[parse.expected-token]: expected `{` to start block
  python_lock.xsh:64:136
    fail f"temporary path is not a regular directory: {directory}" if (directory.is_symlink() ?? false) or !(directory.is_dir() ?? false)
                                                                                                                                         ^ expected `{` to start block

err[parse.expected-expression]: expected expression
  python_lock.xsh:65:7
    Ok(())
        ^ expected expression

err[parse.expected-terminator]: expected statement terminator
  python_lock.xsh:118:57
    fail "uv lock did not produce a regular uv.lock file" if (lock.is_symlink() ?? false) or !(lock.is_file() ?? false)
                                                          ^^ expected statement terminator

err[parse.expected-token]: expected `{` to start block
  python_lock.xsh:118:118
    fail "uv lock did not produce a regular uv.lock file" if (lock.is_symlink() ?? false) or !(lock.is_file() ?? false)
                                                                                                                       ^ expected `{` to start block

err[parse.expected-terminator]: expected statement terminator
  musl.xsh:447:77
    fail f"canonical image source is missing or not a regular file: {source}" if (source.is_symlink() ?? false) or ! (source.is_file() ?? false)
                                                                              ^^ expected statement terminator

err[parse.expected-token]: expected `{` to start block
  musl.xsh:447:143
    fail f"canonical image source is missing or not a regular file: {source}" if (source.is_symlink() ?? false) or ! (source.is_file() ?? false)
                                                                                                                                                ^ expected `{` to start block

err[parse.expected-terminator]: expected statement terminator
  musl.xsh:471:73
    fail f"musl build scratch path is not a regular directory: {scratch}" if (scratch.is_symlink() ?? false) or ! (scratch.is_dir() ?? false)
                                                                          ^^ expected statement terminator

err[parse.expected-token]: expected `{` to start block
  musl.xsh:471:140
    fail f"musl build scratch path is not a regular directory: {scratch}" if (scratch.is_symlink() ?? false) or ! (scratch.is_dir() ?? false)
                                                                                                                                             ^ expected `{` to start block

err[parse.expected-terminator]: expected statement terminator
  musl.xsh:491:55
    fail f"build did not write an OCI index at {index}" if (index.is_symlink() ?? false) or ! (index.is_file() ?? false)
                                                        ^^ expected statement terminator

err[parse.expected-token]: expected `{` to start block
  musl.xsh:491:119
    fail f"build did not write an OCI index at {index}" if (index.is_symlink() ?? false) or ! (index.is_file() ?? false)
                                                                                                                        ^ expected `{` to start block

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  apply.xsh:183:5
      baseline[key] = (baseline.get(key) ?? 0) + 1
      ^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  apply.xsh:208:7
        baseline[key] = left - 1
        ^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  binary_notes.xsh:143:11
            create_block[index] = create_block[index][..start] + "--prerelease " + notes_flag + create_block[index][finish..]
            ^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  network_isolation.xsh:478:39
      if target not in config.recipes { result.exposures += [{file: config.path, command: f"make {target} (no readable recipe)"}] }
                                        ^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  network_isolation.xsh:546:11
            result.exposures = nested.exposures
            ^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  network_isolation.xsh:585:7
        result.tests = result.tests or testing
        ^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  python_ci.xsh:204:5
      lines[index] = item.prefix + updated.value + newline
      ^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  cache_write.xsh:32:27
      if pieces.len() > 1 { fields[pieces[0].trim().lower()] = pieces[1..].join("=").trim() }
                            ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/frozen-stuff/xsh/fleet/github.xsh:390:7
        request.url = page.next
        ^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/frozen-stuff/xsh/fleet/remote_status.xsh:501:7
        latest[position] = found
        ^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  <stdlib/template.xsh>:462:11
            links[latest] = index
            ^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  <stdlib/template.xsh>:469:11
            branches[branches.len() - 1] = index
            ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  <stdlib/template.xsh>:478:11
            links[branches[branches.len() - 1]] = index
            ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  <stdlib/template.xsh>:481:13
              closes[node] = index
              ^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  <stdlib/template.xsh>:503:11
            defines[name] = index
            ^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  <stdlib/template.xsh>:786:11
            scope[pipe.decl[0]] = value
            ^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  <stdlib/template.xsh>:806:7
        scope["$"] = data
        ^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  <stdlib/template.xsh>:855:7
        scope[pipe.decl[0]] = items[position]
        ^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  <stdlib/template.xsh>:857:7
        scope[pipe.decl[0]] = keys[position]
        ^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  <stdlib/template.xsh>:858:7
        scope[pipe.decl[1]] = items[position]
        ^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  <stdlib/template.xsh>:870:3
    vars["$"] = data
    ^^^^^^^^^ unsupported
xsht check: 1 file in 0.61s (thread time by stage: discover 0.00s, load 0.00s, check 0.61s)
