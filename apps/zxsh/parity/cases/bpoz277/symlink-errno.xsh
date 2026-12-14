p"root".mkdir()?
p"outside".mkdir()?
p"outside/item".write("payload")?
p"root/link".symlink(to: p"../outside")?
archive.create(p"input.tar", p"outside", [p"item"], .Tar)?
let root = fs.open_root(p"root")?
match root.extract(p"input.tar", p"link/child", .Tar) {
    Ok(_) => print "extracted"
    Err(e) => print $e.message
}
match archive.create(p"output.tar", p"root", [p"link/item"], .Tar) {
    Ok(_) => print "created"
    Err(e) => print $e.message
}
