import AppKit
import ApplicationServices
import Core

extension Windows {
    // Swaps and restoration share the same settling loop. Do not interrupt
    // an animation with another AX write while geometry is still changing.
    func settleFrames(_ plan: [(Window,Rect)], swapping: Bool = false, completion: @escaping (Bool) -> Void) {
        let start = ProcessInfo.processInfo.systemUptime
        var transitions = [Window:SlotTransition]()
        var timeout = 1.6
        var seen = [Window:Rect]()
        func check() {
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            var complete = true
            var requests = [(Window,Rect,PlacementStep)]()
            for (w,slot) in plan {
                guard let f = w.frame else { completion(false); return }
                if seen[w] != f {
                    Trace.log("sample id=\(CFHash(w.ax)) actual=\(f) target=\(slot)")
                    seen[w] = f
                }
                if transitions[w] == nil && !slot.filled(by:f) {
                    let sent = w.withAnimationSuppressed { ready -> Bool in
                        let pid = w.pid
                        if !ready, NSRunningApplication(processIdentifier:pid)?.bundleIdentifier == "com.googlecode.iterm2" {
                            transitions[w] = SlotTransition(serialized:true)
                            timeout = 3.0
                            Trace.log("serialized fallback id=\(CFHash(w.ax))")
                            return false
                        }
                        let steps = transitions[w,default:SlotTransition()].beginSwap(f,target:slot,at:elapsed)
                        w.writeFrame(slot,steps:steps)
                        transitions[w]?.didWrite(at:ProcessInfo.processInfo.systemUptime-start)
                        return true
                    }
                    if sent { complete = false; continue }
                }
                switch transitions[w,default:SlotTransition()].observe(f,target:slot,at:elapsed,allowGrid:swapping) {
                case .done: continue
                case .wait: complete = false
                case .failed:
                    Trace.log("stalled id=\(CFHash(w.ax)) elapsed=\(elapsed)")
                    NSLog("pair stalled window=%lu actual=%@ target=%@", CFHash(w.ax),
                          String(describing:f), String(describing:slot))
                    completion(false)
                    return
                case .write(let step):
                    complete = false
                    requests.append((w,slot,step))
                }
            }
            if complete || elapsed >= timeout {
                if !complete { Trace.log("timeout elapsed=\(elapsed)"); NSLog("pair timeout") }
                completion(complete)
                return
            }
            for (w,slot,step) in requests {
                let result = w.writeStep(step, target: slot)
                transitions[w]?.didWrite(at:ProcessInfo.processInfo.systemUptime-start)
                if !swapping, result == .success, let frame = w.frame,
                   let next = transitions[w]?.followUp(frame,target:slot,
                       at:ProcessInfo.processInfo.systemUptime-start) {
                    _ = w.writeStep(next, target: slot)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16)) { check() }
        }
        check()
    }
}
