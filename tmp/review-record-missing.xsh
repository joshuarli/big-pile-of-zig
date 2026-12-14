type Options = {mode: Str, table: Bool, archive: Str?, input_archive: Str?}
proc validate(opts) [process] -> Options { opts }
let _ = validate({mode: "in", table: false, archive: null})
