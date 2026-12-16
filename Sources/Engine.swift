import AppKit
import CryptoKit
import Foundation

let identifier = "com.openai.codex"
let logRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Logs/com.openai.codex")
let cli = CommandLine.arguments.contains("--check")
let productCandidates = [
    "/Applications/ChatGPT.app", "/Applications/Codex.app",
    NSHomeDirectory() + "/Applications/ChatGPT.app", NSHomeDirectory() + "/Applications/Codex.app",
]
func running() -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first {
        !$0.isTerminated && $0.activationPolicy == .regular
    }
}
struct Product {
    let path: String
    let doctor: String
    let node: String
    static func locate() throws -> Product {
        let candidates =
            [running()?.bundleURL?.path].compactMap { $0 } + productCandidates
            + [NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)?.path].compactMap { $0 }
        for path in candidates {
            guard Bundle(path: path)?.bundleIdentifier == identifier else { continue }
            let base = path + "/Contents/Resources/"
            for binary in ["codex-cli/CodexCLI.app/Contents/MacOS/codex", "codex-cli/bin/codex", "codex"] {
                if FileManager.default.isExecutableFile(atPath: base + binary) {
                    return Product(path: path, doctor: base + binary, node: base + "cua_node/bin/node")
                }
            }
        }
        throw Problem("未找到带 Codex 的 ChatGPT 客户端。请先安装并登录新版 ChatGPT。")
    }
}
func run(_ program: String, _ args: [String], _ env: [String: String], _ seconds: Double) -> (Int32, String) {
    let task = Process()
    let out = Pipe()
    task.executableURL = URL(fileURLWithPath: program)
    task.arguments = args
    task.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
    var e = ProcessInfo.processInfo.environment.merging(env) { _, v in v }
    e.removeValue(forKey: "NODE_OPTIONS")
    e.removeValue(forKey: "NODE_TLS_REJECT_UNAUTHORIZED")
    task.environment = e
    task.standardInput = FileHandle.nullDevice
    task.standardOutput = out
    task.standardError = FileHandle.nullDevice
    do { try task.run() } catch { return (-1, "") }
    DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [weak task] in
        if let t = task, t.isRunning { t.terminate() }
    }
    let bytes = out.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    return (task.terminationStatus, String(decoding: bytes, as: UTF8.self))
}
struct Prepared {
    let product: Product
    let settings: Settings
    let plan: Plan
    let adapter: Adapter?
    let env: [String: String]
    var fingerprint: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var bytes = (try? encoder.encode(plan)) ?? Data()
        bytes.append(Data((settings.bypass + (env["http_proxy"] ?? "") + product.path).utf8))
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
    func current() -> Bool {
        (try? Settings.current().signature) == settings.signature && (adapter?.child.isRunning ?? true)
    }
}
let cloudCheck = """
    const https = require("node:https");
    const crypto = require("node:crypto");
    const req=https.request({host:"codex-cloud-backend.chatgpt.com",path:"/",
      agent:new https.Agent({proxyEnv:process.env,keepAlive:false}),
      headers:{Connection:"Upgrade",Upgrade:"websocket","Sec-WebSocket-Key":crypto.randomBytes(16).toString("base64"),"Sec-WebSocket-Version":"13"},
      signal:AbortSignal.timeout(7500)});
    req.on("response",res=>{console.log(res.socket.authorized ? res.statusCode : "TLS");res.destroy();});
    req.on("upgrade",(res,socket)=>{console.log(socket.authorized ? res.statusCode : "TLS");socket.destroy();});
    req.on("error",()=>{process.exitCode=1});
    req.end();
    """
func cloudTest(_ app: Product, _ env: [String: String]) -> Bool {
    let result: (Int32, String)
    if FileManager.default.isExecutableFile(atPath: app.node) {
        result = run(app.node, ["-e", cloudCheck], env, 10)
    } else {
        result = run(
            "/usr/bin/curl",
            [
                "-q", "--http1.1", "-s", "--max-time", "8", "--output", "/dev/null", "--write-out",
                "%{response_code}", "-H", "Connection: Upgrade", "-H", "Upgrade: websocket", "-H",
                "Sec-WebSocket-Version: 13", "-H", "Sec-WebSocket-Key: Y2hhdGdwdC10ZXN0LTEyMw==",
                cloudURL.absoluteString,
            ], env, 10)
    }
    let code = result.1.trimmingCharacters(in: .whitespacesAndNewlines)
    if cli { print("Cloud TLS / unauthenticated response:", code.isEmpty ? "failed" : code) }
    return ["401", "101"].contains(code)
}
func modelTest(_ app: Product, _ env: [String: String]) -> Bool {
    let result = run(app.doctor, ["doctor", "--network-only", "--ascii", "--no-color", "--summary"], env, 25)
    let ok = result.1.split(separator: "\n").contains {
        $0.contains("[ok]") && $0.lowercased().contains("websocket")
            && ($0.contains("101") || $0.contains("connected"))
    }
    if cli { print("Codex WebSocket handshake:", ok, "exit:", result.0) }
    return ok
}
typealias ProgressHandler = (Int, String) -> Void
func prepare(_ report: ProgressHandler) throws -> Prepared {
    let product = try Product.locate()
    let settings = try Settings.current()
    report(0, settings.auto ? "正在解析自动代理规则…" : "正在读取 macOS 代理设置…")
    var models = try settings.list(modelURL)
    var clouds = try settings.list(cloudURL)
    if cli && CommandLine.arguments.contains("--test-socks") {
        guard let r = settings.manual("SOCKS") else { throw Problem("没有配置 SOCKS 代理。") }
        models = [r]
        clouds = [r]
    }
    var mi = 0
    var ci = 0
    let deadline = ProcessInfo.processInfo.systemUptime + 55
    var reason = "当前系统代理不可用。"
    for _ in 0..<6 {
        guard models.indices.contains(mi), clouds.indices.contains(ci),
            ProcessInfo.processInfo.systemUptime < deadline
        else { break }
        let plan = Plan(model: models[mi], cloud: clouds[ci], pac: settings.auto)
        if cli { print("Route:", plan.summary, "adapter:", plan.bridge) }
        report(1, plan.summary)
        let adapter = plan.bridge ? try Adapter(plan) : nil
        let env = try launchEnv(settings, plan, adapter?.url)
        let prepared = Prepared(product: product, settings: settings, plan: plan, adapter: adapter, env: env)
        guard cloudTest(product, env) else {
            reason = "ChatGPT 云端接口不可达。请检查代理节点、HTTPS 隧道和网络连接。"
            ci += 1
            if mi + 1 < models.count && models == clouds { mi = ci }
            continue
        }
        report(2, plan.summary)
        guard modelTest(product, env) else {
            reason = "Codex 对话握手未通过。请检查 ChatGPT 登录状态、代理的 WebSocket 支持和客户端版本。"
            mi += 1
            continue
        }
        guard prepared.current() else { throw Problem("检测期间系统代理已变化，请重新检测。") }
        report(3, plan.summary)
        return prepared
    }
    throw Problem(reason + "\n\n已保留当前应用和系统设置。")
}
func cloudState(since: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(secondsFromGMT: 0)
    f.dateFormat = "yyyy/MM/dd"
    let fm = FileManager.default
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    var mostRecent = since
    var state = "unknown"
    for folder in Set([
        f.string(from: Date()), f.string(from: since), f.string(from: Date().addingTimeInterval(-86400)),
    ]) {
        let dir = logRoot.appendingPathComponent(folder)
        let files =
            (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]))
            ?? []
        for file in files
        where file.lastPathComponent.hasPrefix("codex-desktop-") && file.pathExtension == "log" {
            guard
                let date = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate, date >= since,
                let h = try? FileHandle(forReadingFrom: file)
            else { continue }
            defer { try? h.close() }
            guard let end = try? h.seekToEnd() else { continue }
            try? h.seek(toOffset: end > 262144 ? end - 262144 : 0)
            let data = (try? h.read(upToCount: 262144)) ?? Data()
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n").reversed() {
                guard line.contains("app_server_connection.state_changed"), line.contains("hostId=durable "),
                    let ts = iso.date(from: String(line.prefix(24))), ts >= mostRecent
                else { continue }
                mostRecent = ts
                if line.contains("next=connected ") {
                    state = "connected"
                } else if line.contains("next=error ") {
                    state = "error"
                } else {
                    state = "connecting"
                }
                break
            }
        }
    }
    return state
}
