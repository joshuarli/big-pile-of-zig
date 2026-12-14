with root = fs.lock(p"a", nonblocking: true)?, view = fs.lock(p"b", nonblocking: true)? { print $view.path }
print (fs.lock(p"a", nonblocking: true) is Ok(_))
