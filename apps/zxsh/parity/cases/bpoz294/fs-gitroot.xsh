tempdir dir {
  let repo = fp"{dir}/repo"
  fp"{repo}/.git".mkdir(parents: true)
  fp"{repo}/a/b".mkdir(parents: true)
  cd (fp"{repo}/a/b") {
    let root = fs.gitroot()?
    print f"nested {root == repo}"
  }
  cd (repo) {
    print f"top {fs.gitroot()? == repo}"
  }
  let marker = fp"{dir}/file-repo"
  fp"{marker}/sub".mkdir(parents: true)
  fp"{marker}/.git".write("gitdir: elsewhere\n")
  cd (fp"{marker}/sub") {
    print f"file marker {fs.gitroot()? == marker}"
  }
  let dangling = fp"{dir}/dangling-repo"
  fp"{dangling}/sub".mkdir(parents: true)
  fp"{dangling}/.git".symlink(to: p"missing")
  cd (fp"{dangling}/sub") {
    match fs.gitroot() {
      Ok(found) => print f"dangling found {found == dangling}"
      Err(failure) => print f"dangling failed: {failure.message}"
    }
  }
}
cd (p"/") {
  match fs.gitroot() {
    Ok(found) => print f"root found {found}"
    Err(failure) => print f"root failed errno {failure.errno ?? -1}: {failure.message}"
  }
}
