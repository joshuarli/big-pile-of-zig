err[check.regex-literal]: invalid regex literal: look-around is not supported
  binary_notes.xsh:136:22
            let flag = rx"(?u)(?<!\S)--prerelease\b"
                       ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ invalid regular expression

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  binary_notes.xsh:143:11
            create_block[index] = create_block[index][..start] + "--prerelease " + notes_flag + create_block[index][finish..]
            ^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: assignment whose target type could not be checked is not supported by zxsh yet
  cache_write.xsh:32:27
      if pieces.len() > 1 { fields[pieces[0].trim().lower()] = pieces[1..].join("=").trim() }
                            ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported
xsht check: 1 file in 0.06s (thread time by stage: discover 0.00s, load 0.00s, check 0.06s)
