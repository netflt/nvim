"""Keep nvim-gdb's UDP receiver out of GDB's non-thread-safe Python API."""


def _nvimgdb_start(channel, address, busy_reply):
    from contextlib import nullcontext
    from functools import partial

    import gdb

    handle = channel._handle_command
    skipped = {"get-current-frame-location": [], "info-breakpoints": {}, "handle-command": busy_reply}
    busy = False

    def dispatch(command, sock, addr):
        nonlocal busy
        # GDB can pump events inside a command, including while the inferior runs.
        # Keep status polling alive without starting a nested evaluation.
        if busy or channel.state == "running":
            req_id, request, *_ = command.split(None, 2)
            if request in skipped:
                channel._send_response(skipped[request], int(req_id), sock, addr)
                return
            return handle(command, sock, addr)
        busy = True
        try:
            handle(command, sock, addr)
        finally:
            busy = False

    def enqueue(command, sock, addr):
        gdb.post_event(partial(dispatch, command, sock, addr))

    channel._handle_command = enqueue
    # Only GDB's main thread should receive signals such as Ctrl-C.
    with getattr(gdb, "blocked_signals", nullcontext)():
        channel.invoke(address, False)


def _nvimgdb_points():
    """Export ordinary code breakpoints on explicit request, never on a step."""
    import gdb
    import json
    print(json.dumps([[b.location, b.condition or "", b.enabled]
                      for b in gdb.breakpoints() or []
                      if b.type == gdb.BP_BREAKPOINT and not b.temporary and b.location]))


def _nvimgdb_restore(raw):
    import gdb
    import json
    existing = {(b.location, b.condition or "") for b in gdb.breakpoints() or []
                if b.type == gdb.BP_BREAKPOINT and not b.temporary}
    added = 0
    for location, condition, enabled in json.loads(raw):
        if (location, condition) in existing:
            continue
        bp = gdb.Breakpoint(location)
        try:
            if condition:
                bp.condition = condition
            bp.enabled = enabled
        except Exception:
            bp.delete()
            raise
        existing.add((location, condition))
        added += 1
    print("RESTORED", added)
