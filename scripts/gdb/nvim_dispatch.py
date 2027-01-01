"""Keep nvim-gdb's UDP receiver out of GDB's non-thread-safe Python API."""


def _nvimgdb_signs(channel):
    """Annotate the existing reply without running extra GDB commands on each stop."""
    import gdb

    get_breaks = getattr(channel, "_get_breaks", None)
    if not get_breaks or not hasattr(gdb.events, "breakpoint_modified"):
        return
    kinds = {}

    def update(bp):
        if not bp.is_valid():
            return
        kinds.pop(bp.number, None)
        if bp.type not in (gdb.BP_BREAKPOINT, gdb.BP_HARDWARE_BREAKPOINT):
            return
        commands = (getattr(bp, "commands", None) or "").strip().splitlines()
        if (commands and commands[-1].strip() in ("continue", "cont", "c")
                and any(line.lstrip().startswith(("printf ", "print ", "echo ")) for line in commands)):
            kinds[bp.number] = "log"
        elif bp.condition:
            kinds[bp.number] = "conditional"

    def remove(bp):
        kinds.pop(bp.number, None)

    def annotated(fname):
        lines = get_breaks(fname)
        signs = {}
        for line, ids in lines.items():
            # One logical breakpoint can have several addresses on the same line.
            if len(ids) > 1:
                ids[:] = dict.fromkeys(ids)
            if len(ids) == 1 and ids[0] in kinds:
                signs[line] = kinds[ids[0]]
        if signs:
            lines["_signs"] = signs
        return lines

    for bp in gdb.breakpoints() or ():
        update(bp)
    gdb.events.breakpoint_created.connect(update)
    gdb.events.breakpoint_modified.connect(update)
    gdb.events.breakpoint_deleted.connect(remove)
    channel._get_breaks = annotated


def _nvimgdb_variables():
    """Give the Variables window opaque handles to pointers in the current stop."""
    import gdb

    class Pointer:
        def __init__(self, handle, value):
            self.handle = handle
            self.value = value

        def to_string(self):
            return f"@ptr{self.handle}@{self.value.format_string(raw=True)}"

    class Variables(gdb.Command):
        def __init__(self):
            super().__init__("nvim-gdb-variables", gdb.COMMAND_DATA)
            self.values = {}
            self.serial = 0
            for event in (gdb.events.cont, gdb.events.stop, gdb.events.exited):
                event.connect(self.clear)

        def clear(self, event=None):
            self.values.clear()

        def lookup(self, value):
            # The same lookup sees locals, fields and STL pretty-printer children.
            try:
                typ = value.type.strip_typedefs()
                if typ.code != gdb.TYPE_CODE_PTR or len(self.values) >= 4096:
                    return None
                target = typ.target().strip_typedefs()
                if target.code in (gdb.TYPE_CODE_VOID, gdb.TYPE_CODE_FUNC, gdb.TYPE_CODE_METHOD):
                    return None
                if not target.sizeof or value.is_optimized_out or not int(value):
                    return None
            except (gdb.error, RuntimeError, ValueError):
                return None
            self.serial += 1
            self.values[self.serial] = value
            return Pointer(self.serial, value)

        def invoke(self, args, from_tty):
            action, _, command = args.partition(" ")
            if action == "reset":
                self.clear()
            # Never affect the console or evaluate a watch twice to find its type.
            gdb.pretty_printers.insert(0, self.lookup)
            try:
                if action == "deref":
                    value = self.values.get(int(command))
                    if value is None:
                        raise gdb.GdbError("Pointer expired. Refresh the Variables window.")
                    gdb.write(value.dereference().format_string())
                elif command == "info locals":
                    gdb.execute(command)
                elif command.startswith("output "):
                    # Preserve the cast GDB normally shows for a top-level pointer.
                    first = self.serial + 1
                    text = gdb.execute(command, to_string=True)
                    tag = f"@ptr{first}@"
                    if text.startswith(tag) and first in self.values:
                        text = f"{tag}({self.values[first].type}) {text[len(tag):]}"
                    gdb.write(text)
                else:
                    raise gdb.GdbError("Invalid variable query.")
            except gdb.error as error:
                raise gdb.GdbError(str(error)) from None
            finally:
                gdb.pretty_printers.remove(self.lookup)

    Variables()


def _nvimgdb_start(channel, address, busy_reply):
    from contextlib import nullcontext
    from functools import partial

    import gdb

    _nvimgdb_signs(channel)
    _nvimgdb_variables()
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
