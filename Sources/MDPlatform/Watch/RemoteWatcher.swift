import Foundation
import MDCore

// Files on another machine: that machine tells us when something in their folders changes.
//
// One ssh connection, held while the app is open. On the far side a few lines of Python
// ask the kernel for change notices (inotify) on the folders, and print one line whenever
// something changes there. Nothing is installed on that machine and nothing stays behind:
// the program is sent with the connection and ends with it.
//
// The folders ABOVE a watched folder are watched too, for names appearing and vanishing
// only: renaming or moving a folder says nothing to the folders inside it, and without
// this a tracked file whose project was renamed would go on looking present.
//
// It says only THAT something changed; the monitor then looks at the files. Where the far
// side cannot give notices (not Linux, no python3), `isPushing` stays false and those files
// are looked at when the app comes to the front — never on a timer.

final class RemoteWatcher {

    /// The far side. Reads `{"dirs": [...]}` lines on stdin; prints "c" on a change,
    /// "ok" once it can give notices, "no" if it cannot. No single quotes: it is passed
    /// inside them.
    private static let program = #"""
    import sys,os,json,select,ctypes,time
    M=0x8|0x40|0x80|0x100|0x200|0x400|0x800|0x20000000
    A=0x40|0x80|0x100|0x200|0x20000000
    try:
        libc=ctypes.CDLL(None,use_errno=True)
        fd=libc.inotify_init1(0)
        if fd<0: raise OSError("inotify")
        print("ok",flush=True)
    except Exception:
        fd=-1
        print("no",flush=True)
    seen=set()
    buf=b""
    due=0
    while True:
        r,_,_=select.select([0]+([fd] if fd>=0 else []),[],[],(max(0,due-time.time()) if due else None))
        if 0 in r:
            d=os.read(0,65536)
            if not d: break
            buf+=d
            while b"\n" in buf:
                line,buf=buf.split(b"\n",1)
                try: dirs=json.loads(line.decode())["dirs"]
                except Exception: continue
                for p in dirs:
                    if fd>=0 and p not in seen:
                        seen.add(p)
                        libc.inotify_add_watch(fd,p.encode(),M)
                        q=os.path.dirname(p)
                        while q.count("/")>=3:
                            if q not in seen:
                                seen.add(q)
                                libc.inotify_add_watch(fd,q.encode(),A)
                            q=os.path.dirname(q)
        if fd>=0 and fd in r:
            os.read(fd,65536)
            if not due: due=time.time()+0.25
        if due and time.time()>=due:
            due=0
            print("c",flush=True)
    """#

    let host: String
    private let controlPath: String
    private let onChange: () -> Void
    private var process: Process?
    private var input: FileHandle?
    private var folders: Set<String> = []
    private let lock = NSLock()
    private(set) var isPushing = false

    private let options: [String]

    init(host: String, options: [String] = [], controlDirectory: URL, onChange: @escaping () -> Void) {
        self.host = host
        self.options = options
        self.controlPath = controlDirectory.appendingPathComponent("cm-%C").path
        self.onChange = onChange
    }

    deinit { stop() }

    /// Watches the folders these remote paths are in. Called again whenever the set changes,
    /// and whenever the monitor is asked to refresh — which is also when a connection that
    /// dropped is opened again.
    func watch(_ remotePaths: [String]) {
        lock.lock(); defer { lock.unlock() }
        folders = Set(remotePaths.map { ($0 as NSString).deletingLastPathComponent })
        if process?.isRunning != true { start() }
        send()
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        try? input?.close()             // the far side ends when its input closes
        process?.terminate()
        process = nil
        input = nil
        isPushing = false
    }

    // MARK: - With the lock held

    private func start() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh", isDirectory: false)
        process.arguments = ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=6",
                             "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=3",
                             "-o", "ControlMaster=auto", "-o", "ControlPath=\(controlPath)", "-o", "ControlPersist=300"]
                            + options + ["--", host, "python3 -u -c '\(Self.program)'"]
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let text = String(data: handle.availableData, encoding: .utf8) ?? ""
            guard let self, !text.isEmpty else { return }
            for line in text.split(separator: "\n") {
                switch line {
                case "ok": self.isPushing = true;  EventLog.emit("watch.remote", ["host": self.host, "push": true])
                case "no": self.isPushing = false; EventLog.emit("watch.remote", ["host": self.host, "push": false])
                case "c":  self.onChange()
                default:   break
                }
            }
        }
        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            stdout.fileHandleForReading.readabilityHandler = nil
            self.isPushing = false
            EventLog.emit("watch.remote", ["host": self.host, "push": false, "ended": true])
        }
        guard (try? process.run()) != nil else { return }
        self.process = process
        self.input = stdin.fileHandleForWriting
    }

    private func send() {
        guard let input, let data = try? JSONSerialization.data(withJSONObject: ["dirs": Array(folders)]) else { return }
        try? input.write(contentsOf: data + Data("\n".utf8))
    }
}
