# Origin: FsRoot.extract in Rust XSH 2c92eebef (extract_beneath): the
# RelPath destination is placed beneath the retained root without following
# a symlink out of it, takes the same sources and options as archive.extract,
# and fails with the same ArchiveError variants.
run sh -c "mkdir -p src/dir root outside && printf alpha > src/dir/a.txt && printf sentinel > outside/sentinel && tar cf pkg.tar -C src dir"
let root = fs.open_root(p"root")?
root.extract(p"pkg.tar", p"gen/1", .Tar)
print (root.read_text(p"gen/1/dir/a.txt")?)
print (root.extract(p"pkg.tar", p"gen/1", .Tar) is Err(.Collision {..}))
let file_dest = root.extract(p"pkg.tar", p"gen/1/dir/a.txt", .Tar)
print (file_dest is Err(.Collision {..}))
let here = root.extract(p"pkg.tar", p".", .Tar)
print (here is Ok(_))
print (root.read_text(p"dir/a.txt")?)
let bytes_source = root.extract(p"pkg.tar".read_bytes()?, p"gen/2", .Tar, strip_components: 1)
print (bytes_source is Ok(_))
print (root.read_text(p"gen/2/a.txt")?)
let streamed = run.stream --bytes cat pkg.tar
root.extract(streamed, p"gen/3", .Tar)
print (root.read_text(p"gen/3/dir/a.txt")?)
print (root.extract(p"missing.tar", p"gen/4", .Tar) is Err(is NotFound))
print (p"outside/sentinel".read_text()?)
run ln -s ../outside root/link
let through = root.extract(p"pkg.tar", p"link/x", .Tar)
print (through is Ok(_))
print p"outside/x".exists()?
root.close()
run rm -rf src root outside pkg.tar
run sh -c "ls -a | sort"
