let root = fs.tempdir()?
let loc = root.host_path()?
proc show(file: Path, text: Str) [fs, error] {
  file.write(text)?
  if let Err(e) = ssh.connect({host: "127.0.0.1", port: 1, user: "u", key: fp"/nonexistent/key", known_hosts: file}) {
    print f"{e.message} | {ssh.certainty(e)}"
  }
}
let blob = "AAAAC3NzaC1lZDI1NTE5AAAAICZo6yJaA1ODIvYcL4etLDS7bazI/X+IDpBOWxtQDXUT"
show(fp"{loc}/garbage", "garbage\n")
show(fp"{loc}/hashed", f"|1|abc=|def= ssh-ed25519 {blob}\n")
show(fp"{loc}/truncated", "# c\n\n127.0.0.1 ssh-rsa AAAA\n")
show(fp"{loc}/authority", f"@cert-authority * ssh-ed25519 {blob}\n")
show(fp"{loc}/base64", "127.0.0.1 ssh-ed25519 notbase64!!\n")
show(fp"{loc}/listed", f"[127.0.0.1]:1 ssh-ed25519 {blob}\n")
show(fp"{loc}/empty", "")
