p"not.zip".write("not a zip")
if let Err(.Corrupt {message: detail}) = archive.list(p"not.zip", .Zip) { print $detail } else { assert false }
if let Err(.Open {message: detail}) = archive.list(p"missing.tar", .Tar) { print $detail } else { assert false }
