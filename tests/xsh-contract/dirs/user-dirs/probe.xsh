# Directory discovery reads the host process environment, so the probe
# launches a child XSH under an explicit HOME and a user-dirs.dirs fixture.
let xsh = applet.current_exe()?
let home_root = fs.tempdir()?
let home = home_root.host_path()?
fp"{home}/.config".mkdir(parents: true)
fp"{home}/Library/Fonts".mkdir(parents: true)
fp"{home}/.local/share/fonts".mkdir(parents: true)
for name in ["Documents", "Downloads", "Templates", "Music", "Pictures", "Desktop", "Public", "Videos", "Movies"] {
  fp"{home}/{name}".mkdir(parents: true)
}
fp"{home}/.config/user-dirs.dirs".write("XDG_DOCUMENTS_DIR=\"$HOME/Documents\"\nXDG_DOWNLOAD_DIR=\"$HOME/Downloads\"\nXDG_TEMPLATES_DIR=\"$HOME/Templates\"\nXDG_MUSIC_DIR=\"$HOME/Music\"\nXDG_PICTURES_DIR=\"$HOME/Pictures\"\nXDG_DESKTOP_DIR=\"$HOME/Desktop\"\nXDG_PUBLICSHARE_DIR=\"$HOME/Public\"\nXDG_VIDEOS_DIR=\"$HOME/Videos\"\n")
let script = p"inputs/child.xsh"
let body = "unset XDG_CACHE_HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_RUNTIME_DIR; exec \"$1\" \"$2\""
env ({HOME: home}) {
  let observed = run.text sh -c $body sh $xsh $script ?
  p"effects/observed.txt".write(observed)
  print $observed
}
