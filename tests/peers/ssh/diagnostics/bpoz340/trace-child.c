/*
 * Diagnostic-only AMD64 Linux tracer. It launches the disposable fixture
 * itself and uses TRACEME plus inherited fork tracing. Never attaches to
 * another process or sends a test signal: the existing SSH consumer does.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <inttypes.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ptrace.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
#include <linux/ptrace.h>

enum { LIMIT = 64 };
struct child {
    pid_t pid, parent;
    int known, initial, pending_initial, after_exec;
    uint64_t call, argv[3];
    int entry, reset_chld;
};
static struct child children[LIMIT];
static size_t used;
static pid_t command_pid, sender, pending_sender, gate_pid;
static int saw_kill, saw_signal, saw_return, saw_exec, gate_mode;

static void refusal(const char *message) {
    fprintf(stderr, "trace-hold: %s errno=%d\n", message, errno);
    exit(2);
}

static long control(int op, pid_t pid, void *addr, void *arg) {
    errno = 0;
    long result = ptrace(op, pid, addr, arg);
    if (result == -1 && errno) refusal("ptrace unavailable or trace error");
    return result;
}

static struct child *lookup(pid_t pid) {
    for (size_t i = 0; i < used; ++i)
        if (children[i].pid == pid) return &children[i];
    if (used == LIMIT) refusal("trace descendant limit");
    struct child *c = &children[used++];
    memset(c, 0, sizeof(*c));
    c->pid = pid;
    return c;
}

static void resume(pid_t pid, int sig) {
    control(PTRACE_SYSCALL, pid, NULL, (void *)(intptr_t)sig);
}

static int same_dropbear(pid_t pid) {
    char path[64];
    struct stat a, b;
    snprintf(path, sizeof(path), "/proc/%d/exe", pid);
    if (stat(path, &a) || stat("/usr/sbin/dropbear", &b)) refusal("cannot bind tracee image");
    return a.st_dev == b.st_dev && a.st_ino == b.st_ino;
}

static int disposition(pid_t pid) {
    char path[64], line[256];
    unsigned long long caught = 0, blocked = 0;
    int have_caught = 0, have_blocked = 0;
    snprintf(path, sizeof(path), "/proc/%d/status", pid);
    FILE *f = fopen(path, "r");
    if (!f) refusal("cannot read own tracee status");
    while (fgets(line, sizeof(line), f)) {
        if (sscanf(line, "SigCgt: %llx", &caught) == 1) have_caught = 1;
        if (sscanf(line, "SigBlk: %llx", &blocked) == 1) have_blocked = 1;
    }
    fclose(f);
    if (!have_caught || !have_blocked) refusal("missing tracee signal disposition");
    unsigned long long bit = 1ull << (SIGTERM - 1);
    printf("disposition pid=%d term_caught=%d term_blocked=%d\n",
           pid, !!(caught & bit), !!(blocked & bit));
    return (caught & bit) && !(blocked & bit);
}

static void register_child(pid_t parent, pid_t pid) {
    struct child *c = lookup(pid);
    if (c->known) refusal("duplicate fork observation");
    c->known = 1;
    c->parent = parent;
    printf("fork parent=%d child=%d\n", parent, pid);
    if (c->pending_initial) {
        c->initial = 1;
        c->pending_initial = 0;
        resume(pid, 0);
    }
}

static int syscall_stop(struct child *c) {
    struct ptrace_syscall_info si;
    memset(&si, 0, sizeof(si));
    if (control(PTRACE_GET_SYSCALL_INFO, c->pid, (void *)sizeof(si), &si) <= 0)
        refusal("missing syscall metadata");
    if (si.op == PTRACE_SYSCALL_INFO_ENTRY) {
        c->entry = 1;
        c->call = si.entry.nr;
        for (size_t i = 0; i < 3; ++i) c->argv[i] = si.entry.args[i];
        c->reset_chld = 0;
        /* Observe only the disposition word of the exact inherited handler
         * reset. Never inspect command text, environment, key or payload. */
        if (c->call == SYS_rt_sigaction && c->argv[0] == SIGCHLD &&
            c->argv[1] && c->parent > 0 && !command_pid &&
            same_dropbear(c->pid)) {
            long handler = control(PTRACE_PEEKDATA, c->pid,
                                   (void *)(uintptr_t)c->argv[1], NULL);
            c->reset_chld = handler == 0;
        }
        if (c->call == SYS_kill && command_pid && c->argv[0] == (uint64_t)command_pid &&
            c->argv[1] == SIGTERM) {
            if (pending_sender || saw_kill || c->pid != lookup(command_pid)->parent)
                refusal("unexpected or repeated TERM send entry");
            pending_sender = c->pid;
            printf("term-send-entry sender=%d target=%d\n", pending_sender, command_pid);
        }
        if (c->pid == command_pid && c->call == SYS_rt_sigreturn && saw_signal && !saw_exec) {
            ++saw_return;
            printf("handler-return pid=%d before_exec=1\n", c->pid);
        }
        return 0;
    }
    if (si.op != PTRACE_SYSCALL_INFO_EXIT || !c->entry) return 0;
    c->entry = 0;
    if (c->reset_chld && !si.exit.is_error && si.exit.rval == 0 && !command_pid) {
        if (!same_dropbear(c->pid) || !disposition(c->pid))
            refusal("candidate child lacks caught unblocked pre-exec TERM");
        command_pid = c->pid;
        printf("command-child pid=%d parent=%d marker=successful_sigchld_default\n", c->pid, c->parent);
        if (gate_mode) {
            gate_pid = command_pid;
            printf("gate-held pid=%d\n", gate_pid);
            return 1; /* parent and every other descendant stay runnable */
        }
    }
    if (c->call == SYS_kill && command_pid && c->argv[0] == (uint64_t)command_pid &&
        c->argv[1] == SIGTERM) {
        if (c->pid != pending_sender || c->pid != lookup(command_pid)->parent || si.exit.is_error || si.exit.rval != 0)
            refusal("TERM send did not succeed from owning peer process");
        if (++saw_kill != 1) refusal("multiple TERM sends to command child");
        sender = c->pid;
        pending_sender = 0;
        printf("term-send sender=%d target=%d result=0\n", sender, command_pid);
        if (gate_mode) {
            if (gate_pid != command_pid || saw_exec) refusal("TERM after commanded gate escaped");
            printf("gate-release pid=%d\n", gate_pid);
            resume(gate_pid, 0);
            gate_pid = 0;
        }
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 3 || (strcmp(argv[1], "gate") && strcmp(argv[1], "observe")) ||
        strcmp(argv[2], "/usr/local/bin/entry.sh"))
        refusal("expected gate or observe and exact fixture entry");
    gate_mode = !strcmp(argv[1], "gate");
    setvbuf(stdout, NULL, _IOLBF, 0);
    alarm(85);
    pid_t root = fork();
    if (root < 0) refusal("fixture fork failed");
    if (!root) {
        if (ptrace(PTRACE_TRACEME, 0, NULL, NULL) == -1) {
            perror("trace-hold: PTRACE_TRACEME");
            _exit(2);
        }
        raise(SIGSTOP);
        execl(argv[2], argv[2], (char *)NULL);
        _exit(127);
    }

    int status;
    if (waitpid(root, &status, 0) != root || !WIFSTOPPED(status) ||
        WSTOPSIG(status) != SIGSTOP) refusal("default-policy tracing refused");
    struct child *main_child = lookup(root);
    main_child->known = main_child->initial = 1;
    long options = PTRACE_O_TRACESYSGOOD | PTRACE_O_TRACEFORK |
        PTRACE_O_TRACEVFORK | PTRACE_O_TRACECLONE | PTRACE_O_TRACEEXEC |
        PTRACE_O_EXITKILL;
    control(PTRACE_SETOPTIONS, root, NULL, (void *)options);
    printf("trace-start root=%d mode=%s\n", root, argv[1]);
    resume(root, 0);

    for (;;) {
        pid_t pid = waitpid(-1, &status, __WALL);
        if (pid < 0) {
            if (errno == EINTR) continue;
            refusal("wait terminated before requested evidence");
        }
        struct child *c = lookup(pid);
        if (WIFEXITED(status) || WIFSIGNALED(status)) {
            if (pid == command_pid) {
                printf("command-death pid=%d signal=%d exit=%d\n", pid,
                       WIFSIGNALED(status) ? WTERMSIG(status) : 0,
                       WIFEXITED(status) ? WEXITSTATUS(status) : -1);
            }
            if (pid == root) refusal("fixture root exited");
            continue;
        }
        if (!WIFSTOPPED(status)) refusal("unexpected trace wait status");
        int sig = WSTOPSIG(status);
        unsigned event = (unsigned)status >> 16;
        if (!c->known) {
            if (sig != SIGSTOP || event) refusal("foreign or unregistered tracee");
            c->pending_initial = 1;
            continue; /* fork event may be reported after initial child stop */
        }
        if (!c->initial && !event && sig == SIGSTOP) {
            c->initial = 1;
            resume(pid, 0);
            continue;
        }
        if (event == PTRACE_EVENT_FORK || event == PTRACE_EVENT_VFORK || event == PTRACE_EVENT_CLONE) {
            unsigned long newborn = 0;
            control(PTRACE_GETEVENTMSG, pid, NULL, &newborn);
            register_child(pid, (pid_t)newborn);
            resume(pid, 0);
        } else if (event == PTRACE_EVENT_EXEC) {
            ++c->after_exec;
            if (pid == command_pid) {
                if (same_dropbear(pid)) refusal("command-child exec is still dropbear");
                ++saw_exec;
                printf("command-exec pid=%d after_term=%d after_handler_return=%d\n",
                       pid, saw_signal, saw_return);
            }
            resume(pid, 0);
        } else if (event) {
            refusal("unexpected ptrace event");
        } else if (sig == (SIGTRAP | 0x80)) {
            if (!syscall_stop(c)) resume(pid, 0);
        } else {
            if (pid == command_pid && sig == SIGTERM) {
                siginfo_t info;
                control(PTRACE_GETSIGINFO, pid, NULL, &info);
                if ((!saw_kill && !pending_sender) || info.si_pid != (sender ? sender : pending_sender) || ++saw_signal != 1)
                    refusal("TERM delivery not bound to owning peer send");
                int before = !saw_exec && same_dropbear(pid);
                int caught = disposition(pid);
                if (gate_mode && (!before || !caught)) refusal("no caught pre-exec delivery");
                if (!gate_mode && before) refusal("ready control delivered before exec");
                printf("term-delivery pid=%d sender=%d si_code=%d before_exec=%d caught=%d\n",
                       pid, info.si_pid, info.si_code, before, caught);
            }
            resume(pid, sig); /* deliver unchanged; never invent another TERM */
        }
    }
}
