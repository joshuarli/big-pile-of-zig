proc show(value) { print $value }
proc relay(callback, value) { callback(value); 1 }
relay(show, {number: 1})?
