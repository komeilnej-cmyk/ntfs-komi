import SwiftUI
import DiskArbitration
import ServiceManagement
import AppKit

let libexecDir = "/usr/local/libexec/ntfskomi"
let helperPath = libexecDir + "/ntfskomi-helper"
var installCommand: String {
    let base = Bundle.main.resourcePath ?? ("/Applications/NTFS Komi.app/Contents/Resources")
    return "sudo bash '" + base + "/install-privileged.sh'"
}

enum VState { case system, writable, unmounted }

struct Vol: Identifiable {
    var id: String { bsd }
    var bsd: String
    var name: String
    var size: Int64
    var state: VState
    var mountPoint: String?
}

enum EjectResult { case ok, busy(String), failed(String) }

struct NProc { var pid: Int32; var bsd: String; var mp: String }

func logLine(_ s: String) {
    let path = NSHomeDirectory() + "/Library/Logs/NTFSKomi.log"
    let line = ISO8601DateFormatter().string(from: Date()) + " " + s + "\n"
    if let h = FileHandle(forWritingAtPath: path) {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile()
    } else {
        FileManager.default.createFile(atPath: path, contents: line.data(using: .utf8))
    }
}

@discardableResult
func run(_ path: String, _ args: [String], timeout: Double? = nil) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return (127, "\(error)") }
    var wi: DispatchWorkItem? = nil
    if let t = timeout {
        let w = DispatchWorkItem { if p.isRunning { p.terminate() } }
        wi = w
        DispatchQueue.global().asyncAfter(deadline: .now() + t, execute: w)
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    wi?.cancel()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
}

func sudoHelper(_ args: [String]) -> (Int32, String) {
    let r = run("/usr/bin/sudo", ["-n", helperPath] + args)
    if args.first != "ping" { logLine("helper \(args.joined(separator: " ")) -> \(r.0) \(r.1.prefix(200))") }
    return r
}

/// ntfs-3g / ntfs-3g-user processes: pid, bsd name, mount point (found via the process list)
func ntfs3gProcs() -> [NProc] {
    let (_, out) = run("/bin/ps", ["-axww", "-o", "pid=,command="])
    var res: [NProc] = []
    for raw in out.split(separator: "\n") {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard line.contains("ntfs-3g"), let r = line.range(of: " /dev/disk") else { continue }
        guard let sp0 = line.firstIndex(of: " "), let pid = Int32(line[line.startIndex..<sp0]) else { continue }
        let rest = "disk" + String(line[r.upperBound...])
        guard let sp = rest.firstIndex(of: " ") else { continue }
        let bsd = String(rest[rest.startIndex..<sp])
        var mp = String(rest[rest.index(after: sp)...])
        if let o = mp.range(of: " -o ") { mp = String(mp[mp.startIndex..<o.lowerBound]) }
        if bsd.hasPrefix("disk") && mp.hasPrefix("/") { res.append(NProc(pid: pid, bsd: bsd, mp: mp)) }
    }
    return res
}

func ntfs3gMounts() -> [String: String] {
    var d: [String: String] = [:]
    for p in ntfs3gProcs() { d[p.bsd] = p.mp }
    return d
}

func isMounted(_ mp: String) -> Bool {
    let (_, out) = run("/sbin/mount", [])
    return out.contains(" on \(mp) (")
}

/// FUSE-T mounts under /Volumes: mount point list
func fuseMountPoints() -> [String] {
    let (_, out) = run("/sbin/mount", [])
    var res: [String] = []
    for line in out.split(separator: "\n") {
        let l = String(line)
        guard l.contains("(fuse-t,"), let a = l.range(of: " on "), let b = l.range(of: " (", options: .backwards) else { continue }
        let mp = String(l[a.upperBound..<b.lowerBound])
        if mp.hasPrefix("/Volumes/") { res.append(mp) }
    }
    return res
}

func sanitize(_ s: String) -> String {
    var n = s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map { String($0) }.joined()
    for ch in ["/", ":", ",", "\\"] { n = n.replacingOccurrences(of: ch, with: "_") }
    n = n.trimmingCharacters(in: .whitespaces)
    while n.hasPrefix(".") || n.hasPrefix("-") { n.removeFirst() }
    if n.isEmpty { n = "NTFS" }
    return String(n.prefix(60))
}

/// Which programs hold files open on the volume (non-root lsof, short timeout)
func holders(_ mp: String) -> String {
    let (_, out) = run("/usr/sbin/lsof", ["-F", "pc", mp], timeout: 8)
    var seen: [String] = []
    var pid = ""
    for line in out.split(separator: "\n") {
        if line.hasPrefix("p") { pid = String(line.dropFirst()) }
        else if line.hasPrefix("c") {
            let e = "\(line.dropFirst()) (pid \(pid))"
            if !seen.contains(e) { seen.append(e) }
        }
    }
    return seen.isEmpty ? "" : "Held open by: " + seen.joined(separator: ", ")
}

func showAlert(_ title: String, _ text: String) {
    DispatchQueue.main.async {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.alertStyle = .warning
        a.runModal()
    }
}

final class Monitor: ObservableObject {
    static var cliMode = false

    @Published var vols: [Vol] = []
    @Published var status = "Ready"
    @Published var busy = false
    @Published var helperOK = false
    @Published var autoMount: Bool { didSet { UserDefaults.standard.set(autoMount, forKey: "autoMount"); if autoMount { scheduleRefresh() } } }
    @Published var launchAtLogin: Bool
    @Published var useFSKit: Bool { didSet { UserDefaults.standard.set(useFSKit, forKey: "useFSKit") } }

    private var session: DASession?
    private var disks: [String: DADisk] = [:]
    private var appearedAt: [String: Date] = [:]
    private var pending = false
    private var failed = Set<String>()
    private var noAuto = Set<String>()
    private var fsCache: [String: String] = [:]
    private var cleaning = Set<Int32>()
    private var known: [String: String]

    init() {
        autoMount = Monitor.cliMode ? false : ((UserDefaults.standard.object(forKey: "autoMount") as? Bool) ?? true)
        useFSKit = (UserDefaults.standard.object(forKey: "useFSKit") as? Bool) ?? true
        launchAtLogin = SMAppService.mainApp.status == .enabled
        known = (UserDefaults.standard.dictionary(forKey: "knownNTFS") as? [String: String]) ?? [:]
        startSession()
        checkHelper()
        scheduleRefresh()
        Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.refresh() }
        if !Monitor.cliMode { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { SetupWindow.showIfNeeded() } }
    }

    private func startSession() {
        guard let s = DASessionCreate(kCFAllocatorDefault) else { return }
        session = s
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        DARegisterDiskAppearedCallback(s, nil, { disk, c in
            guard let c = c else { return }
            Unmanaged<Monitor>.fromOpaque(c).takeUnretainedValue().diskEvent(disk, appeared: true)
        }, ctx)
        DARegisterDiskDisappearedCallback(s, nil, { disk, c in
            guard let c = c else { return }
            Unmanaged<Monitor>.fromOpaque(c).takeUnretainedValue().diskEvent(disk, appeared: false)
        }, ctx)
        DARegisterDiskDescriptionChangedCallback(s, nil, nil, { disk, _, c in
            guard let c = c else { return }
            Unmanaged<Monitor>.fromOpaque(c).takeUnretainedValue().diskEvent(disk, appeared: true)
        }, ctx)
        DASessionSetDispatchQueue(s, DispatchQueue.main)
    }

    fileprivate func diskEvent(_ disk: DADisk, appeared: Bool) {
        guard let c = DADiskGetBSDName(disk) else { return }
        let bsd = String(cString: c)
        if appeared {
            disks[bsd] = disk
            if appearedAt[bsd] == nil {
                appearedAt[bsd] = Date()
                // re-check after macOS has had time to do its own (read-only) mount
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.refresh() }
            }
        } else {
            disks[bsd] = nil
            appearedAt[bsd] = nil
            failed.remove(bsd); noAuto.remove(bsd); fsCache[bsd] = nil
            logLine("disk disappeared: \(bsd)")
        }
        scheduleRefresh()
    }

    func scheduleRefresh() {
        if pending { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            self?.pending = false
            self?.refresh()
        }
    }

    func checkHelper() {
        DispatchQueue.global().async {
            let (c, _) = sudoHelper(["ping"])
            DispatchQueue.main.async { self.helperOK = (c == 0) }
        }
    }

    private func fsType(_ bsd: String) -> String {
        if let c = fsCache[bsd] { return c }
        let (_, out) = run("/usr/sbin/diskutil", ["info", "-plist", "/dev/" + bsd])
        var t = ""
        if let data = out.data(using: .utf8),
           let pl = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] {
            t = ((pl["FilesystemType"] as? String) ?? (pl["FilesystemName"] as? String) ?? "").lowercased()
        }
        if !t.isEmpty { fsCache[bsd] = t }
        return t
    }

    func refresh() {
        if !helperOK && !Monitor.cliMode { checkHelper() }
        let procs = ntfs3gProcs()
        var mounts: [String: String] = [:]
        for p in procs { mounts[p.bsd] = p.mp }
        var list: [Vol] = []
        for (bsd, disk) in disks {
            guard let d = DADiskCopyDescription(disk) as? [String: Any] else { continue }
            if (d[kDADiskDescriptionDeviceInternalKey as String] as? Bool) == true { continue }
            if (d[kDADiskDescriptionMediaWholeKey as String] as? Bool) == true { continue }
            let kind = d[kDADiskDescriptionVolumeKindKey as String] as? String
            let content = (d[kDADiskDescriptionMediaContentKey as String] as? String ?? "").uppercased()
            let contentMatch = ["WINDOWS_NTFS", "EBD0A0A2-B9E5-4433-87C0-68B6B72699C7"].contains(content)
            var uuid = ""
            if let u = d[kDADiskDescriptionMediaUUIDKey as String], CFGetTypeID(u as CFTypeRef) == CFUUIDGetTypeID() {
                uuid = CFUUIDCreateString(nil, (u as! CFUUID)) as String
            }
            let mp = mounts[bsd]
            if mp == nil {
                if let k = kind, k != "ntfs" { continue }
                if kind == nil {
                    // not mounted by macOS: make sure it really is NTFS
                    if !(known[uuid] != nil || (contentMatch && fsType(bsd).contains("ntfs"))) { continue }
                }
            }
            let sysPath = (d[kDADiskDescriptionVolumePathKey as String] as? URL)?.path
            var name = d[kDADiskDescriptionVolumeNameKey as String] as? String ?? ""
            if let mp = mp { name = (mp as NSString).lastPathComponent }
            if name.isEmpty { name = known[uuid] ?? "" }
            if name.isEmpty { name = d[kDADiskDescriptionMediaNameKey as String] as? String ?? bsd }
            if !uuid.isEmpty && (kind == "ntfs" || mp != nil) && known[uuid] != name {
                known[uuid] = name
                UserDefaults.standard.set(known, forKey: "knownNTFS")
            }
            let size = (d[kDADiskDescriptionMediaSizeKey as String] as? NSNumber)?.int64Value ?? 0
            let st: VState = mp != nil ? .writable : ((kind == "ntfs" && sysPath != nil) ? .system : .unmounted)
            list.append(Vol(bsd: bsd, name: name, size: size, state: st, mountPoint: mp ?? sysPath))
        }
        list.sort { $0.bsd < $1.bsd }
        vols = list
        if !busy && !Monitor.cliMode { cleanupStale(procs) }
        if autoMount && !busy && helperOK {
            let now = Date()
            if let v = list.first(where: {
                ($0.state == .system || $0.state == .unmounted) && !failed.contains($0.bsd) && !noAuto.contains($0.bsd)
                    && now.timeIntervalSince(appearedAt[$0.bsd] ?? now) >= 4
            }) {
                logLine("auto-mount \(v.bsd) (\(v.name))")
                mountWritable(v, auto: true)
            }
        }
    }

    // MARK: stale mount cleanup

    /// Kill ntfs-3g processes whose device is gone and force-unmount their mount; also unmount ghost fuse-t mounts without a server.
    func cleanupStale(_ procs: [NProc]) {
        for p in procs where !FileManager.default.fileExists(atPath: "/dev/" + p.bsd) && !cleaning.contains(p.pid) {
            cleaning.insert(p.pid)
            logLine("stale: pid \(p.pid) \(p.bsd) at \(p.mp) (device gone)")
            DispatchQueue.global().async {
                Monitor.cleanOne(p)
                DispatchQueue.main.async { self.cleaning.remove(p.pid); self.scheduleRefresh() }
            }
        }
        let served = Set(procs.map { $0.mp })
        for mp in fuseMountPoints() where !served.contains(mp) {
            logLine("ghost fuse-t mount without server: \(mp)")
            DispatchQueue.global().async {
                run("/usr/sbin/diskutil", ["unmount", "force", mp])
                _ = sudoHelper(["release", "/dev/disk999s999", (mp as NSString).lastPathComponent])
                DispatchQueue.main.async { self.scheduleRefresh() }
            }
        }
    }

    static func cleanOne(_ p: NProc) {
        if isMounted(p.mp) {
            var (c, _) = run("/usr/sbin/diskutil", ["unmount", "force", p.mp])
            if c != 0 { (c, _) = sudoHelper(["unmount", p.mp]) }
        }
        for _ in 0..<6 { if kill(p.pid, 0) != 0 { break }; usleep(500_000) }
        if kill(p.pid, 0) == 0 {
            kill(p.pid, SIGTERM); sleep(2)
            if kill(p.pid, 0) == 0 { kill(p.pid, SIGKILL) }
        }
        _ = sudoHelper(["release", "/dev/" + p.bsd, (p.mp as NSString).lastPathComponent])
    }

    // MARK: actions

    func mountWritable(_ v: Vol, auto: Bool = false) {
        guard !busy else { return }
        busy = true
        status = "Mounting “\(v.name)”…"
        DispatchQueue.global().async {
            let err = Monitor.doMount(v, fskit: self.useFSKit)
            DispatchQueue.main.async {
                self.busy = false
                if let err = err, err.hasPrefix("NOTE:") {
                    self.status = "“\(v.name)” is writable (NFS)"
                    showAlert("Mounted with NFS instead", String(err.dropFirst(5)))
                    if let mp = ntfs3gMounts()[v.bsd] { NSWorkspace.shared.open(URL(fileURLWithPath: mp)) }
                } else if let err = err {
                    self.failed.insert(v.bsd)
                    self.status = "Mount failed: “\(v.name)”"
                    showAlert("Writable mount failed — \(v.name)", err)
                } else {
                    self.status = "“\(v.name)” is now writable ✅"
                    if let mp = ntfs3gMounts()[v.bsd] { NSWorkspace.shared.open(URL(fileURLWithPath: mp)) }
                }
                self.refresh()
            }
        }
    }

    static func doMount(_ v: Vol, fskit: Bool) -> String? {
        let dev = "/dev/" + v.bsd
        let name = sanitize(v.name)
        let mp = "/Volumes/" + name
        logLine("doMount \(dev) name=\(name) fskit=\(fskit) state=\(v.state)")
        if v.state == .system {
            let (c, o) = run("/usr/sbin/diskutil", ["unmount", dev])
            if c != 0 { return "Could not unmount the read-only volume (is a file open on the drive?):\n" + o }
        }
        func restore() { if v.state == .system { run("/usr/sbin/diskutil", ["mount", dev]) } }
        func probeFailed(_ code: Int32, _ out: String) -> String {
            return "Safety check (probe --readwrite) failed with code \(code). Nothing was written.\n\n" + out + "\n\nWindows probably left the drive hibernated or not cleanly shut down (Fast Startup / Hibernate). Boot Windows and do a full Shut down, then try again."
        }
        var note = ""
        if fskit {
            // FSKit must run as the normal user (never root): root only probes and hands the device to the user.
            let (pc, po) = sudoHelper(["prepare", dev, name])
            if pc != 0 { restore(); return probeFailed(pc, po) }
            let log = "/tmp/ntfskomi-fskit.log"
            let rc = runLogged(libexecDir + "/ntfs-3g-user", [dev, mp, "-o", "backend=fskit,volname=\(name),rw,noatime,noappledouble"], log: log)
            var ok = false
            for _ in 0..<12 {
                if rc == 0 && ntfs3gMounts()[v.bsd] != nil && isMounted(mp) { ok = true; break }
                usleep(500_000)
            }
            if ok { logLine("fskit mount ok \(mp)"); return nil }
            let tail = (try? String(contentsOfFile: log, encoding: .utf8)) ?? ""
            let fuseLog = (try? String(contentsOfFile: NSHomeDirectory() + "/Library/Logs/fuse-t/fuse-t.log", encoding: .utf8)).map { $0.split(separator: "\n").suffix(3).joined(separator: "\n") } ?? ""
            note = "The FSKit backend did not work (exit \(rc)), so the drive was mounted with NFS instead (works the same but shows as a network volume in Finder).\n\n" + tail + "\n" + fuseLog
            logLine("fskit failed: \(tail) | \(fuseLog)")
            for p in ntfs3gProcs() where p.bsd == v.bsd { kill(p.pid, SIGTERM) }
            _ = sudoHelper(["release", dev, name])
        }
        let (pc, po) = sudoHelper(["probe", dev])
        if pc != 0 { restore(); return probeFailed(pc, po) }
        let (mc, mo) = sudoHelper(["mount", dev, name, "nfs"])
        if mc != 0 {
            restore()
            return "ntfs-3g could not mount the drive (code \(mc)):\n" + mo
        }
        for _ in 0..<10 {
            if ntfs3gMounts()[v.bsd] != nil { return note.isEmpty ? nil : "NOTE:" + note }
            usleep(300_000)
        }
        return "The mount command succeeded but no ntfs-3g process is running for this drive."
    }

    /// Runs a program with stdout/stderr going to a log file (so a daemonizing child can't hold a pipe open).
    static func runLogged(_ path: String, _ args: [String], log: String) -> Int32 {
        FileManager.default.createFile(atPath: log, contents: nil)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        if let fh = FileHandle(forWritingAtPath: log) { p.standardOutput = fh; p.standardError = fh }
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return 127 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// Unmount our writable volume. Never kills a server while the volume is still mounted.
    static func unmountVolume(_ v: Vol, mp: String, force: Bool) -> EjectResult {
        let name = (mp as NSString).lastPathComponent
        logLine("unmountVolume \(mp) force=\(force)")
        if isMounted(mp) {
            var (c, o) = run("/usr/sbin/diskutil", force ? ["unmount", "force", mp] : ["unmount", mp])
            if c != 0 && !force {
                let first = o
                (c, o) = sudoHelper(["unmount", mp])
                if c != 0 { o = first }
            }
            if c != 0 {
                if isMounted(mp) {
                    if force { return .failed("Force unmount failed:\n" + o) }
                    return .busy(o + "\n" + holders(mp))
                }
            }
        }
        for _ in 0..<20 { if !ntfs3gProcs().contains(where: { $0.mp == mp }) { break }; usleep(300_000) }
        for p in ntfs3gProcs() where p.mp == mp && !isMounted(mp) { kill(p.pid, SIGTERM) }
        _ = sudoHelper(["release", "/dev/" + v.bsd, name])
        return .ok
    }

    static func doEject(_ v: Vol, force: Bool) -> EjectResult {
        if v.state == .writable, let mp = v.mountPoint {
            let r = unmountVolume(v, mp: mp, force: force)
            if case .ok = r {} else { return r }
        }
        let whole = v.bsd.replacingOccurrences(of: "s[0-9]+$", with: "", options: .regularExpression)
        if force { run("/usr/sbin/diskutil", ["unmountDisk", "force", "/dev/" + whole]) }
        let (c, o) = run("/usr/sbin/diskutil", ["eject", "/dev/" + whole])
        logLine("eject \(whole) force=\(force) -> \(c) \(o.prefix(200))")
        if c != 0 {
            let low = o.lowercased()
            if low.contains("busy") || low.contains("dissent") || low.contains("in use") || low.contains("using it") {
                return .busy(o + "\n" + (v.mountPoint.map { holders($0) } ?? ""))
            }
            return .failed(o)
        }
        return .ok
    }

    func revert(_ v: Vol) {
        guard !busy, let mp = v.mountPoint else { return }
        busy = true
        noAuto.insert(v.bsd)
        status = "Reverting “\(v.name)” to read-only…"
        DispatchQueue.global().async {
            var err: String? = nil
            switch Monitor.unmountVolume(v, mp: mp, force: false) {
            case .ok:
                let (c, o) = run("/usr/sbin/diskutil", ["mount", "/dev/" + v.bsd])
                if c != 0 { err = o }
            case .busy(let t): err = "The volume is in use:\n" + t
            case .failed(let t): err = t
            }
            DispatchQueue.main.async {
                self.busy = false
                self.status = err == nil ? "“\(v.name)” is read-only again" : "Error"
                if let e = err { showAlert("Could not revert to read-only", e) }
                self.refresh()
            }
        }
    }

    func eject(_ v: Vol, force: Bool = false) {
        guard !busy else { return }
        busy = true
        noAuto.insert(v.bsd)
        status = "Ejecting “\(v.name)”…"
        DispatchQueue.global().async {
            let r = Monitor.doEject(v, force: force)
            DispatchQueue.main.async {
                self.busy = false
                switch r {
                case .ok:
                    self.status = "“\(v.name)” ejected safely ✅"
                case .failed(let e):
                    self.status = "Eject failed"
                    showAlert("Eject failed", e)
                case .busy(let t):
                    self.status = "“\(v.name)” is in use"
                    self.askForce(v, t)
                }
                self.refresh()
            }
        }
    }

    private func askForce(_ v: Vol, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "“\(v.name)” is in use"
        a.informativeText = text + "\n\nClose those apps and try again, or force eject (unsaved data on the drive can be lost)."
        a.alertStyle = .warning
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Force eject")
        if a.runModal() == .alertSecondButtonReturn { eject(v, force: true) }
    }

    func setLaunch(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            showAlert("Launch at login", "\(error)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

struct MenuContent: View {
    @ObservedObject var m: Monitor

    func stateText(_ s: VState) -> String {
        switch s {
        case .system: return "read-only (macOS)"
        case .writable: return "writable ✅"
        case .unmounted: return "not mounted"
        }
    }

    var body: some View {
        if !m.helperOK {
            Text("⚠️ Admin helper not installed")
            Button("Copy install command (paste in Terminal)") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(installCommand, forType: .string)
                m.status = "Install command copied"
            }
            Button("Check again") { m.checkHelper() }
            Divider()
        }
        if m.vols.isEmpty { Text("No NTFS drive connected") }
        ForEach(m.vols) { v in
            Menu("\(v.name) — \(stateText(v.state)) (\(ByteCountFormatter.string(fromByteCount: v.size, countStyle: .file)))") {
                if v.state != .writable {
                    Button("Mount writable") { m.mountWritable(v) }
                        .disabled(m.busy || !m.helperOK)
                }
                if let mp = v.mountPoint {
                    Button("Open in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: mp)) }
                }
                if v.state == .writable {
                    Button("Revert to read-only") { m.revert(v) }.disabled(m.busy)
                }
                Button("Eject safely") { m.eject(v) }.disabled(m.busy)
            }
        }
        Divider()
        Text(m.status)
        Toggle("Auto-mount writable when plugged in", isOn: $m.autoMount)
        Toggle("Show as real disk in Finder (FSKit, experimental)", isOn: $m.useFSKit)
        Toggle("Launch at login", isOn: Binding(get: { m.launchAtLogin }, set: { m.setLaunch($0) }))
        Divider()
        Button("Setup & checks…") { SetupWindow.show() }
        Button("Quit") { NSApplication.shared.terminate(nil) }
    }
}

/// Headless test mode:  NTFSKomi --cli list | mount BSD | eject BSD [force] | cleanup
enum CLI {
    static func runCommand(_ args: [String]) -> Never {
        Monitor.cliMode = true
        let m = Monitor()
        RunLoop.main.run(until: Date().addingTimeInterval(3))
        m.refresh()
        func find(_ bsd: String) -> Vol? { m.vols.first { $0.bsd == bsd } }
        switch args.first ?? "list" {
        case "list":
            for v in m.vols { print("\(v.bsd) | \(v.name) | \(v.state) | \(v.mountPoint ?? "-") | \(v.size)") }
        case "mount":
            guard args.count > 1, let v = find(args[1]) else { print("volume not found"); exit(2) }
            let r = Monitor.doMount(v, fskit: true)
            print("mount result:", r ?? "OK")
        case "eject":
            guard args.count > 1, let v = find(args[1]) else { print("volume not found"); exit(2) }
            let r = Monitor.doEject(v, force: args.count > 2 && args[2] == "force")
            switch r {
            case .ok: print("eject result: OK")
            case .busy(let t): print("eject result: BUSY\n" + t)
            case .failed(let t): print("eject result: FAILED\n" + t)
            }
        case "checks":
            let st = readSetupStatus()
            print("fuseT=\(st.fuseT) helper=\(st.helper) fskit=\(String(describing: st.fskit)) allOK=\(st.allOK)")
        case "cleanup":
            m.cleanupStale(ntfs3gProcs())
            RunLoop.main.run(until: Date().addingTimeInterval(8))
            print("cleanup done")
        default: print("unknown command")
        }
        exit(0)
    }
}

@main
struct NTFSKomiApp: App {
    @StateObject var m = Monitor()
    init() {
        let a = CommandLine.arguments
        if a.count > 1 && a[1] == "--cli" { CLI.runCommand(Array(a.dropFirst(2))) }
    }
    var body: some Scene {
        MenuBarExtra {
            MenuContent(m: m)
        } label: {
            Image(systemName: m.vols.contains(where: { $0.state == .writable }) ? "externaldrive.fill" : "externaldrive")
        }
        .menuBarExtraStyle(.menu)
    }
}


// MARK: - First-run setup checks (onboarding)

struct SetupStatus {
    var fuseT: Bool
    var helper: Bool
    var fskit: Bool?
    var allOK: Bool { fuseT && helper && (fskit ?? false) }
}

func readSetupStatus() -> SetupStatus {
    let fm = FileManager.default
    let fuse = fm.fileExists(atPath: "/usr/local/lib/libfuse-t.dylib") && fm.fileExists(atPath: "/Applications/fuse-t.app")
    let helper = sudoHelper(["ping"]).0 == 0
    var fskit: Bool? = nil
    let p = NSHomeDirectory() + "/Library/Group Containers/group.com.apple.fskit.settings/enabledModules.plist"
    if let d = fm.contents(atPath: p),
       let arr = (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String] {
        fskit = arr.contains("org.fuset.fskit-srv.module")
    } else if !fm.fileExists(atPath: p) {
        fskit = false
    }
    return SetupStatus(fuseT: fuse, helper: helper, fskit: fskit)
}

final class SetupModel: ObservableObject {
    @Published var s = SetupStatus(fuseT: false, helper: false, fskit: nil)
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    var timer: Timer?
    init() {
        recheck()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.recheck() }
    }
    func recheck() {
        DispatchQueue.global().async {
            let st = readSetupStatus()
            DispatchQueue.main.async { self.s = st }
        }
    }
    func setLaunch(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { showAlert("Launch at login", "\(error)") }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("NTFS Komi setup").font(.title2).bold()
            Text("NTFS Komi needs these three things to write to NTFS drives. This window re-checks automatically.")
                .foregroundStyle(.secondary)
            row(ok: model.s.fuseT, title: "FUSE-T 1.2.9 or newer",
                detail: "The NTFS Komi installer normally installs it. If it is missing, run NTFS Komi Installer.pkg again, or download the FUSE-T installer and double-click it.") {
                Button("Download FUSE-T") { NSWorkspace.shared.open(URL(string: "https://github.com/macos-fuse-t/fuse-t/releases/latest")!) }
            }
            row(ok: model.s.helper, title: "NTFS Komi helper",
                detail: "Lets the app safety-check and mount drives without asking for your password each time. Run NTFS Komi Installer.pkg again to install it.") {
                EmptyView()
            }
            row(ok: model.s.fskit ?? false, title: "FUSE-T file system extension (FSKit)",
                detail: "Open System Settings › General › Login Items & Extensions, switch to “By Category”, click the (i) next to File System Extensions and turn on fuse-t. If fuse-t is not listed, open the FUSE-T app once first.") {
                HStack {
                    Button("Open FUSE-T app") { NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/fuse-t.app")) }
                    Button("Open System Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                    }
                }
            }
            Divider()
            Toggle("Launch NTFS Komi at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunch($0) }))
            Text("Tip: in Windows, turn off Fast Startup (Control Panel › Power Options › Choose what the power buttons do) and always shut Windows down fully before moving the drive to this Mac. Otherwise NTFS Komi will refuse to write to it, to protect your data.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                if model.s.allOK { Text("All set ✅").bold() }
                Button(model.s.allOK ? "Done" : "Close") { close() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540)
    }

    @ViewBuilder
    func row<B: View>(ok: Bool, title: String, detail: String, @ViewBuilder buttons: () -> B) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? Color.green : Color.orange).font(.title2)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).bold()
                if !ok {
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    buttons()
                }
            }
        }
    }
}

enum SetupWindow {
    static var window: NSWindow?
    static var model: SetupModel?
    static func show() {
        if let w = window { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil); return }
        let m = SetupModel()
        model = m
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 460), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "NTFS Komi Setup"
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: SetupView(model: m, close: { SetupWindow.close() }))
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
    static func close() {
        model?.timer?.invalidate()
        window?.close()
        window = nil
        model = nil
    }
    static func showIfNeeded() {
        DispatchQueue.global().async {
            let s = readSetupStatus()
            if !s.allOK { DispatchQueue.main.async { show() } }
        }
    }
}
