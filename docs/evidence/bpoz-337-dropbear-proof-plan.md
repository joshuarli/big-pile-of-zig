# BPOZ-337 hosted fixture proof (inert)

Exact fixture-only source `a8c144c8ebaf491b77e223d6deeb8a88eeaf2646`.
One Linux AMD64 ordinary hosted job, no PR/default trigger; coordinator
activates only `dot/bpoz337-dropbear-proof-activate` after runner capacity.
The existing pinned qualification image supplies the fixture's jaq tool;
the test runner itself is native host, not a shipped musl/Crabc build.

The existing peer gate executes unchanged scenario inventory on the
repaired fixture source, recording authentic exit and all nine case
verdicts. The exact resulting pinned Dropbear image ID then drives the
independent old-root-keygen negative (mode 0600, uid0, unreadable by the
ordinary runner) and new invoking-UID helper positive (same donor image,
owned mode 0600). Actual Docker daemon admission is checked with the
precise newly generated host key in known_hosts: authorized user key
runs a known command, wrong generated key is refused, and client
negotiation advertises publickey but no password method. No password
or account state changes, no trust bypass, no generated private keys
uploaded.

The ordinary pinned peer image IDs are reused by the existing rekey
harness, without rebuilding those tags; the original special
short-threshold pinned donor remains separate and its resulting image ID
is recorded. The four named existing rekey cases must all pass.
Final proof rejects any skip (including the formerly allowed Dropbear
cancel skip), any missing case, any failed source/identity/admission
control or any rekey failure. Evidence upload always runs.

Workflow YAML/Bash and embedded Python syntax checked, no hosted proof
started at staging time. Native product qualification remains separate.
