let root = fs.tempdir()?
let _ = { closed: root.close(), captured: [1] |> map { root.exists(p".") } }
