import Foundation
import MDCore

// Files on another machine, reached over ssh.
//
// Why this exists: after a file is changed in place on the server, reading it through
// the SMB mount returned the OLD text padded with NUL bytes for more than ten seconds
// (measured 2026-12-25). ssh reads what is actually there.
//
// How it stays safe: the command line sent to the server is a CONSTANT. Paths and text
// travel as JSON on stdin and are never part of a shell string, so nothing a path
// contains can be executed.

final class SSHTransport: FileTransport {

    /// The whole remote side. No single quotes inside: it is passed in single quotes.
    private static let helper = #"""
    import sys,json,os,base64,tempfile,stat
    r=json.load(sys.stdin)
    op=r["op"]
    def st(p):
        s=os.stat(p)
        return [s.st_mtime,s.st_size]
    def put(p,data):
        p=os.path.realpath(p)
        fd,t=tempfile.mkstemp(prefix=".mdw-",dir=os.path.dirname(p))
        try:
            with os.fdopen(fd,"wb") as f:
                f.write(data)
                f.flush()
                os.fsync(f.fileno())
            try: mode=stat.S_IMODE(os.stat(p).st_mode)
            except OSError:
                u=os.umask(0)
                os.umask(u)
                mode=0o666&~u
            os.chmod(t,mode)
            os.replace(t,p)
        except BaseException:
            try: os.unlink(t)
            except OSError: pass
            raise
        return st(p)
    try:
        o={}
        if op=="read":
            with open(r["path"],"rb") as f: d=f.read()
            o={"data":base64.b64encode(d).decode(),"stamp":st(r["path"])}
        elif op=="write":
            o={"stamp":put(r["path"],base64.b64decode(r["data"]))}
        elif op=="save":
            p=r["path"]
            m=base64.b64decode(r["data"])
            try:
                with open(p,"rb") as f: d=f.read()
            except FileNotFoundError: d=None
            b=r.get("base")
            if d is None or d==m or (b is not None and d==base64.b64decode(b)):
                o={"stamp":put(p,m)}
            else:
                o={"theirs":base64.b64encode(d).decode(),"stamp":st(p)}
        elif op=="grep":
            q=r["query"].lower()
            hits=[]
            for p in r["paths"]:
                n=0
                try:
                    with open(p,encoding="utf-8",errors="replace") as f:
                        for i,l in enumerate(f,1):
                            if q in l.lower():
                                hits.append([p,i,l.strip()[:400]])
                                n+=1
                                if n>=r["each"]: break
                except OSError: pass
                if len(hits)>=r["limit"]: break
            o={"hits":hits}
        elif op=="stamps":
            m={}
            for p in r["paths"]:
                try: m[p]=st(p)
                except OSError: pass
            o={"stamps":m}
        elif op=="exists":
            o={"exists":os.path.exists(r["path"])}
        elif op=="list":
            p=r["path"]
            o={"entries":[n for n in sorted(os.listdir(p)) if not n.startswith(".")]}
        elif op=="mkdir":
            os.makedirs(r["path"],exist_ok=True)
        elif op=="move":
            if os.path.exists(r["to"]): raise OSError("destination exists")
            os.rename(r["path"],r["to"])
        elif op=="delete":
            os.unlink(r["path"])
        elif op=="find":
            q=r["query"].lower()
            hits=[]
            skip=set(r.get("skip",[]))
            for d,ds,fs in os.walk(r["root"]):
                ds[:]=[x for x in ds if not x.startswith(".") and x not in skip]
                for n in fs:
                    if n.startswith("."): continue
                    if not n.lower().endswith(tuple(r["extensions"])): continue
                    p=os.path.join(d,n)
                    if q in p.lower():
                        hits.append(p)
                        if len(hits)>=r["limit"]: break
                if len(hits)>=r["limit"]: break
            o={"paths":hits}
        elif op=="index":
            import zlib
            root=r["root"]
            skip=set(r.get("skip",[]))
            ext=tuple(r["extensions"])
            names=[]
            for d,ds,fs in os.walk(root):
                ds[:]=[x for x in ds if not x.startswith(".") and x not in skip]
                for n in fs:
                    if not n.startswith(".") and n.lower().endswith(ext): names.append(os.path.join(d,n)[len(root)+1:])
            c=zlib.compressobj(9,zlib.DEFLATED,-15)
            o={"index":base64.b64encode(c.compress("\n".join(names).encode())+c.flush()).decode()}
        elif op=="home":
            o={"home":os.path.expanduser("~")}
        elif op=="share":
            import subprocess
            t=subprocess.run(["testparm","-s","--section-name",r["name"]],capture_output=True,text=True).stdout
            o={"path":""}
            for l in t.splitlines():
                if l.strip().startswith("path ="): o={"path":l.split("=",1)[1].strip()}
        else:
            raise ValueError("unknown op")
        o["ok"]=True
    except Exception as e:
        o={"ok":False,"error":str(e)}
    json.dump(o,sys.stdout)
    """#

    let host: String
    /// `-p 2222`, `-i key` — as the user gave them (SSHTarget).
    let options: [String]
    private let controlPath: String

    init(host: String, options: [String] = [], controlDirectory: URL) {
        self.host = host
        self.options = options
        try? FileManager.default.createDirectory(at: controlDirectory, withIntermediateDirectories: true)
        // %C is ssh's own hash of the connection, so the socket path stays short.
        self.controlPath = controlDirectory.appendingPathComponent("cm-%C").path
    }

    // MARK: - FileTransport

    func read(_ path: String) throws -> FileContents {
        let reply = try call(["op": "read", "path": path])
        guard let b64 = reply["data"] as? String, let data = Data(base64Encoded: b64) else {
            throw FileSystemError.remote("\(host) sent no data.")
        }
        let (text, encoding) = try TextCodec.decode(data)
        return FileContents(text: text, modified: Self.stamp(reply["stamp"])?.modified, encoding: encoding)
    }

    func write(_ text: String, encoding: UInt, to path: String) throws -> Date? {
        let data = try TextCodec.encode(text, encoding: encoding)
        let reply = try call(["op": "write", "path": path, "data": data.base64EncodedString()])
        return Self.stamp(reply["stamp"])?.modified
    }

    /// The check and the write in one trip. The machine compares bytes; when it refuses,
    /// the texts are compared here too, so a file whose bytes differ only in how the same
    /// text is encoded is still written.
    func write(_ text: String, encoding: UInt, to path: String, ifStill base: String?) throws -> WriteOutcome {
        var request: [String: Any] = ["op": "save", "path": path,
                                      "data": try TextCodec.encode(text, encoding: encoding).base64EncodedString()]
        if let base { request["base"] = try TextCodec.encode(base, encoding: encoding).base64EncodedString() }
        let reply = try call(request)
        let modified = Self.stamp(reply["stamp"])?.modified
        guard let b64 = reply["theirs"] as? String, let data = Data(base64Encoded: b64) else { return .wrote(modified) }
        let (theirs, theirEncoding) = try TextCodec.decode(data)
        if Conflict.mayWrite(base: base, disk: theirs, mine: text) {
            return .wrote(try write(text, encoding: encoding, to: path))
        }
        return .refused(FileContents(text: theirs, modified: modified, encoding: theirEncoding))
    }

    func search(_ query: String, in paths: [String], limit: Int) throws -> [(path: String, line: Int, text: String)] {
        let reply = try call(["op": "grep", "query": query, "paths": paths, "limit": limit, "each": ContentSearch.perFile])
        return ((reply["hits"] as? [[Any]]) ?? []).compactMap { hit in
            guard hit.count == 3, let path = hit[0] as? String, let line = (hit[1] as? NSNumber)?.intValue,
                  let text = hit[2] as? String else { return nil }
            return (path, line, ContentSearch.shown(text, around: query.lowercased()))
        }
    }

    func stamps(of paths: [String]) throws -> [String: FileStamp] {
        let reply = try call(["op": "stamps", "paths": paths])
        var out: [String: FileStamp] = [:]
        for (path, raw) in (reply["stamps"] as? [String: Any]) ?? [:] {
            if let stamp = Self.stamp(raw) { out[path] = stamp }
        }
        return out
    }

    func exists(_ path: String) throws -> Bool {
        (try call(["op": "exists", "path": path])["exists"] as? Bool) ?? false
    }

    func contents(of path: String) throws -> [String] {
        let names = (try call(["op": "list", "path": path])["entries"] as? [String]) ?? []
        return names.map { path + "/" + $0 }
    }

    func createDirectory(at path: String) throws { _ = try call(["op": "mkdir", "path": path]) }

    func move(_ path: String, to destination: String) throws {
        _ = try call(["op": "move", "path": path, "to": destination])
    }

    var hasTrash: Bool { false }

    func delete(_ path: String) throws { _ = try call(["op": "delete", "path": path]) }

    /// Files under `root` whose path contains `query`. Used to find a file by a fragment.
    func find(_ query: String, under root: String, extensions: [String], limit: Int) throws -> [String] {
        let reply = try call(["op": "find", "root": root, "query": query, "limit": limit,
                              "extensions": extensions.map { "." + $0 },
                              "skip": Self.skippedFolders])
        return (reply["paths"] as? [String]) ?? []
    }

    /// Every file with one of `extensions` under `root`, as full paths.
    ///
    /// Sent relative to the root and compressed: the plain list was 950 KB for 9,300 files,
    /// which took over ten seconds on a slow link and starved every other call meanwhile.
    ///
    /// `inBackground` runs it at the lowest priority on that machine. Nobody is waiting
    /// for a background refresh, and on a busy machine a walk of ten thousand folders at
    /// normal priority slowed the user's own opens and saves to three seconds (measured).
    func index(under root: String, extensions: [String], inBackground: Bool = false) throws -> [String] {
        let reply = try call(["op": "index", "root": root, "extensions": extensions.map { "." + $0 },
                              "skip": Self.skippedFolders], lowPriority: inBackground)
        guard let b64 = reply["index"] as? String, let packed = Data(base64Encoded: b64) else { return [] }
        let raw = packed.isEmpty ? Data() : try (packed as NSData).decompressed(using: .zlib) as Data
        return (String(data: raw, encoding: .utf8) ?? "")
            .split(separator: "\n").map { root + "/" + $0 }
    }

    private static let skippedFolders = ["node_modules", "_worktrees", "venv", "dist", "build", "target", "logs"]

    /// The user's home folder on that machine. Also the cheapest proof that it can be reached.
    func home() throws -> String {
        (try call(["op": "home"])["home"] as? String) ?? ""
    }

    /// The folder a file share of this name serves on that machine, or nil when it has none.
    func sharePath(_ share: String) throws -> String? {
        let path = (try call(["op": "share", "name": share])["path"] as? String) ?? ""
        return path.isEmpty ? nil : path
    }

    // MARK: - The call

    /// Thrown when the machine could not be reached at all, as opposed to it answering
    /// with an error. The caller may fall back to another way in.
    struct Unreachable: Error { let detail: String }

    private func call(_ request: [String: Any], lowPriority: Bool = false) throws -> [String: Any] {
        let process = Process()
        process.executableURL = URL.file("/usr/bin/ssh")
        process.arguments = [
            "-T",
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=4",
            "-o", "ServerAliveInterval=3",
            "-o", "ServerAliveCountMax=2",
            "-o", "ControlMaster=auto",
            "-o", "ControlPath=\(controlPath)",
            "-o", "ControlPersist=300",
        ] + options + [
            "--", host,
            (lowPriority ? "nice -n 19 " : "") + "python3 -c '\(Self.helper)'",
        ]
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch { throw Unreachable(detail: error.localizedDescription) }

        input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: request))
        try? input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let complaint = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()

        guard process.terminationStatus == 0,
              let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // 255 is ssh itself failing: no route, refused, auth. Anything else with no
            // usable reply means the far side cannot run the helper.
            throw Unreachable(detail: complaint.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard reply["ok"] as? Bool == true else {
            throw FileSystemError.remote((reply["error"] as? String) ?? "\(host) refused the request.")
        }
        return reply
    }

    private static func stamp(_ raw: Any?) -> FileStamp? {
        guard let pair = raw as? [Any], pair.count == 2,
              let mtime = (pair[0] as? NSNumber)?.doubleValue,
              let size = (pair[1] as? NSNumber)?.uint64Value else { return nil }
        return FileStamp(modified: Date(timeIntervalSince1970: mtime), size: size)
    }
}
