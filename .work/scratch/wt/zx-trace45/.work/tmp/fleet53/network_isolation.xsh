err[check.regex-literal]: invalid regex literal: look-around is not supported
  network_isolation.xsh:295:14
    let rule = rx"(?u)^([^:=#\s][^:=#]*?)\s*(::?)(?!=)(.*)$"
               ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ invalid regular expression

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
  cache_write.xsh:32:27
      if pieces.len() > 1 { fields[pieces[0].trim().lower()] = pieces[1..].join("=").trim() }
                            ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported
xsht check: 1 file in 0.05s (thread time by stage: discover 0.00s, load 0.00s, check 0.05s)
