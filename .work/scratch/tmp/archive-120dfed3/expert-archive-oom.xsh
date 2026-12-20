assert archive.extract(b"", p"unused", .Tar, members: [p"../escape"]) is Err(_)
