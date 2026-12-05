proc halt() { exit 4 }
proc caller() [fs] { halt() }
caller()
