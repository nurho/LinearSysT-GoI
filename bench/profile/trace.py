# Single-step one run of generated C under lldb and count how often each
# instruction of run_once (or of main, where run_once is inlined) executes.
# Slow (about 300 steps a second): use small programs only (ack3_2, ch4).
#
# usage: TRACE_BIN=BIN TRACE_OUT=PCS xcrun lldb -b -o "command script import bench/profile/trace.py"
#   BIN built with -O2 -g (object kept, dsymutil run); TRACE_MAX caps the steps.
import lldb, os, collections
def __lldb_init_module(debugger, internal_dict):
    debugger.SetAsync(False)
    exe = os.environ['TRACE_BIN']; out = os.environ['TRACE_OUT']; cap = int(os.environ.get('TRACE_MAX', '3000000'))
    target = debugger.CreateTarget(exe)
    bp = target.BreakpointCreateByName('run_once')
    proc = target.LaunchSimple(None, None, os.getcwd())
    thread = proc.GetSelectedThread()
    frame = thread.GetFrameAtIndex(0)
    fn = frame.GetFunction() if frame.GetFunction().IsValid() else frame.GetSymbol()
    start = fn.GetStartAddress().GetLoadAddress(target)
    end = fn.GetEndAddress().GetLoadAddress(target)
    target.BreakpointDelete(bp.GetID())
    hist = collections.Counter(); n = 0
    depth = thread.GetNumFrames()
    while n < cap:
        pc = thread.GetFrameAtIndex(0).GetPC()
        if not (start <= pc < end): break
        hist[pc - start] += 1; n += 1
        thread.StepInstruction(True)
    with open(out, 'w') as f:
        f.write('# start 0x%x steps %d\n' % (start, n))
        for off, c in sorted(hist.items()): f.write('%d %d\n' % (off, c))
    proc.Kill()
