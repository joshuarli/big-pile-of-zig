let child = spawn run /usr/bin/true ?
exit { waited: wait child, pid: child.pid }.pid
