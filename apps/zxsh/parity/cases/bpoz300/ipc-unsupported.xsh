if let Err(e) = linux.posix_semaphore_value(b"missing\0suffix") { print "sem ${e.message} ${e.errno ?? -1}" }
if let Err(e) = linux.posix_message_queue_messages(b"/missing") { print "mq ${e.message}" }
if let Err(e) = linux.system_v_semaphore_element(-1, 0) { print "sysv ${e.message}" }
print linux.system_v_semaphore_element(0, 0)?.waiting_for_zero
