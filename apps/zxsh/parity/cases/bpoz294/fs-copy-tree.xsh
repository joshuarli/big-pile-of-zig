type CopyStats = {files: Int, dirs: Int, symlinks: Int}

proc show(outcome: Result[CopyStats], dir: Path) -> Str {
  match outcome {
    Ok(stats) => f"ok files {stats.files} dirs {stats.dirs} symlinks {stats.symlinks}"
    Err(failure) => f"failed errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message.replace(f"{dir}", with: "DIR")}"
  }
}

tempdir dir {
  let src = fp"{dir}/src"
  fp"{src}/a/b".mkdir(parents: true)
  fp"{src}/top.txt".write("top", mode: 0o640)
  fp"{src}/a/mid.txt".write("mid")
  fp"{src}/a/b/deep.txt".write("deep", mode: 0o755)
  fp"{src}/link".symlink(to: p"top.txt")
  fp"{src}/a/b".chmod(0o750)
  print show(fs.copy_tree(src, fp"{dir}/copy"), dir)
  print fp"{dir}/copy/a/b/deep.txt".read_text()?
  print f"modes {fs.stat(fp"{dir}/copy/top.txt")?.mode.bit_and(0o777)} {fs.stat(fp"{dir}/copy/a/b/deep.txt")?.mode.bit_and(0o777)} {fs.stat(fp"{dir}/copy/a/b")?.mode.bit_and(0o777)}"
  print f"link {fp"{dir}/copy/link".readlink()?}"
  print show(fs.copy_tree(src, fp"{dir}/copy"), dir)
  print show(fs.copy_tree(src, fp"{dir}/copy", overwrite: true), dir)
  print show(fs.copy_tree(src, fp"{dir}/deep/er/copy"), dir)
  print show(fs.copy_tree(src, fp"{dir}/nope/copy", parents: false), dir)
  print show(fs.copy_tree(fp"{src}/top.txt", fp"{dir}/x"), dir)
  print show(fs.copy_tree(fp"{dir}/absent", fp"{dir}/x"), dir)
  print show(fs.copy_tree(src, fp"{src}/top.txt"), dir)
  fp"{dir}/dlink".symlink(to: p"copy")
  print show(fs.copy_tree(src, fp"{dir}/dlink", overwrite: true), dir)
  print show(fs.copy_tree(src, fp"{dir}/followed", follow_symlinks: true), dir)
  print f"followed link is file {fs.stat(fp"{dir}/followed/link", follow_symlinks: false)?.kind}"
  let clash = fp"{dir}/clash"
  fp"{clash}/top.txt".mkdir(parents: true)
  print show(fs.copy_tree(src, clash, overwrite: true), dir)
  fs.mkfifo(fp"{src}/pipe", 0o600)
  print show(fs.copy_tree(src, fp"{dir}/withpipe"), dir)
}
