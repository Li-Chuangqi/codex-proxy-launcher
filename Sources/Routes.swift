import CFNetwork
import Darwin
import Foundation
import SystemConfiguration

struct Problem: LocalizedError {
    let text: String
    init(_ s: String) { text = s }
    var errorDescription: String? { text }
}
struct Route: Codable, Equatable, Hashable {
    enum Kind: String, Codable { case direct, http, socks }
    let kind: Kind
    var host = ""
    var port = 0
    static let direct = Route(kind: .direct)
    var address: String { (host.contains(":") ? "[\(host)]" : host) + ":\(port)" }
    var description: String {
        switch kind {
        case .direct: return "直连 / 系统隧道"
        case .http: return "HTTP · " + address
        case .socks: return "SOCKS5 · " + address
        }
    }
    static func proxy(_ kind: Kind, _ name: String?, _ number: Int?) -> Route? {
        guard let raw = name, let port = number, (1...65535).contains(port) else { return nil }
        var host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.first == "[" && host.last == "]" { host = String(host.dropLast().dropFirst()) }
        if host.contains(":") {
            var ip = in6_addr()
            guard inet_pton(AF_INET6, host, &ip) == 1 else { return nil }
        } else {
            guard !host.isEmpty, host.count <= 253,
                host.range(of: "^[a-z0-9_.-]+$", options: .regularExpression) != nil,
                !host.hasPrefix("."), !host.contains("..")
            else { return nil }
        }
        return Route(kind: kind, host: host, port: port)
    }
}
let modelURL = URL(string: "https://chatgpt.com/backend-api/codex/responses")!
let cloudURL = URL(string: "https://codex-cloud-backend.chatgpt.com/")!
typealias Dict = [String: Any]
final class PendingPAC {
    var proxies: [Dict]?
    var done = false
}
func evaluatePAC(_ entry: Dict, _ target: URL) throws -> [Dict] {
    let box = PendingPAC()
    var context = CFStreamClientContext(
        version: 0, info: Unmanaged.passUnretained(box).toOpaque(), retain: nil, release: nil,
        copyDescription: nil)
    let callback: CFProxyAutoConfigurationResultCallback = { ptr, items, error in
        let result = Unmanaged<PendingPAC>.fromOpaque(ptr).takeUnretainedValue()
        if error == nil { result.proxies = items as? [Dict] }
        result.done = true
    }
    let source: CFRunLoopSource
    if let u = entry[kCFProxyAutoConfigurationURLKey as String] as? URL,
        ["https", "http", "file"].contains(u.scheme?.lowercased() ?? "")
    {
        source = CFNetworkExecuteProxyAutoConfigurationURL(u as CFURL, target as CFURL, callback, &context)
    } else if let js = entry[kCFProxyAutoConfigurationJavaScriptKey as String] as? String {
        source = CFNetworkExecuteProxyAutoConfigurationScript(
            js as CFString, target as CFURL, callback, &context)
    } else {
        throw Problem("无法识别系统 PAC 地址。请检查“自动代理配置”。")
    }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
    defer { CFRunLoopSourceInvalidate(source) }
    let until = ProcessInfo.processInfo.systemUptime + 8
    while !box.done && ProcessInfo.processInfo.systemUptime < until {
        CFRunLoopRunInMode(.defaultMode, 0.10, true)
    }
    guard let items = box.proxies, !items.isEmpty else { throw Problem("PAC 规则读取失败或超时。请检查自动代理地址，确认网络可用后重试。") }
    return items
}
struct Settings {
    let p: Dict
    static func current() throws -> Settings {
        guard let s = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? Dict else {
            throw Problem("无法读取 macOS 网络设置，请检查网络连接。")
        }
        return Settings(p: s)
    }
    func enabled(_ key: String) -> Bool { (p[key + "Enable"] as? NSNumber)?.boolValue == true }
    var auto: Bool {
        enabled("ProxyAutoConfig") || enabled("ProxyAutoDiscovery") || p["ProxyAutoConfigJavaScript"] != nil
    }
    var signature: NSDictionary {
        let keys = [
            "HTTP", "HTTPS", "SOCKS", "ProxyAuto", "ExceptionsList", "ExcludeSimpleHostnames", "__SCOPED__",
            "__SUPPLEMENTAL__",
        ]
        return p.filter { item in keys.contains { item.key.hasPrefix($0) } } as NSDictionary
    }
    var bypass: String {
        var result = ["localhost", "127.0.0.1", "[::1]", "::1", ".localhost", ".local"]
        if !auto {
            for item in (p["ExceptionsList"] as? [String]) ?? [] {
                guard item.range(of: "^[a-zA-Z0-9_.*:/\\[\\]-]+$", options: .regularExpression) != nil,
                    !result.contains(item)
                else { continue }
                result.append(item)
            }
        }
        return result.joined(separator: ",")
    }
    func manual(_ proto: String) -> Route? {
        guard enabled(proto) else { return nil }
        return Route.proxy(
            proto == "SOCKS" ? .socks : .http, p[proto + "Proxy"] as? String, p[proto + "Port"] as? Int)
    }
    func list(_ url: URL) throws -> [Route] {
        guard
            let entries = CFNetworkCopyProxiesForURL(url as CFURL, p as CFDictionary).takeRetainedValue()
                as? [Dict]
        else { throw Problem("系统未返回可用的代理规则。") }
        var routes = [Route]()
        func add(_ r: Route) { if !routes.contains(r) { routes.append(r) } }
        func parse(_ entry: Dict, _ allowPAC: Bool) throws {
            let type = entry[kCFProxyTypeKey as String] as? String ?? ""
            if type == kCFProxyTypeNone as String {
                add(.direct)
                return
            }
            if allowPAC
                && [
                    kCFProxyTypeAutoConfigurationURL as String,
                    kCFProxyTypeAutoConfigurationJavaScript as String,
                ].contains(type)
            {
                for e in try evaluatePAC(entry, url) { try parse(e, false) }
                return
            }
            guard entry[kCFProxyUsernameKey as String] == nil && entry[kCFProxyPasswordKey as String] == nil
            else { throw Problem("系统代理要求账户认证。请先通过代理客户端完成认证。") }
            let kind: Route.Kind
            if [kCFProxyTypeHTTP as String, kCFProxyTypeHTTPS as String].contains(type) {
                kind = .http
            } else if type == kCFProxyTypeSOCKS as String {
                kind = .socks
            } else {
                return
            }
            if let r = Route.proxy(
                kind, entry[kCFProxyHostNameKey as String] as? String,
                entry[kCFProxyPortNumberKey as String] as? Int)
            {
                add(r)
            }
        }
        for entry in entries {
            try parse(entry, true)
            if let t = entry[kCFProxyTypeKey as String] as? String,
                [
                    kCFProxyTypeAutoConfigurationURL as String,
                    kCFProxyTypeAutoConfigurationJavaScript as String,
                ].contains(t)
            {
                break
            }
        }
        // Only HTTP enabled: use it for HTTPS if its CONNECT capability is verified.
        if !auto && !enabled("HTTPS") && !enabled("SOCKS") && enabled("HTTP") {
            var equivalent = p
            equivalent["HTTPSEnable"] = 1
            equivalent["HTTPSProxy"] = p["HTTPProxy"]
            equivalent["HTTPSPort"] = p["HTTPPort"]
            return try Settings(p: equivalent).list(url)
        }
        if !auto && routes.first?.kind == .http, let other = manual("SOCKS") { add(other) }
        guard !routes.isEmpty else { throw Problem("系统代理地址或端口无效，请检查网络设置。") }
        return routes
    }
}
struct Plan: Codable, Equatable {
    let model: Route
    let cloud: Route
    let pac: Bool
    var bridge: Bool { pac || model != cloud || model.kind == .socks }
    var summary: String {
        let s = model == cloud ? model.description : "对话 \(model.description)\n云端 \(cloud.description)"
        return (pac ? "PAC · " : "") + s
    }
}
let managedKeys = ["https_proxy", "http_proxy", "all_proxy", "wss_proxy", "ws_proxy", "no_proxy"]
func launchEnv(_ settings: Settings, _ plan: Plan, _ adapted: String?) throws -> [String: String] {
    var env = [String: String]()
    for k in managedKeys {
        env[k] = ""
        env[k.uppercased()] = ""
    }
    func set(_ key: String, _ value: String) {
        env[key] = value
        env[key.lowercased()] = value
    }
    set("NO_PROXY", settings.bypass)
    if let addr = adapted {
        set("HTTPS_PROXY", addr)
    } else if plan.bridge {
        throw Problem("本机代理适配服务尚未就绪。")
    } else if plan.model.kind == .http {
        set("HTTPS_PROXY", "http://" + plan.model.address)
    }
    if !settings.auto, let route = settings.manual("HTTP") { set("HTTP_PROXY", "http://" + route.address) }
    env["NODE_USE_ENV_PROXY"] = (env["HTTPS_PROXY"] ?? "").isEmpty ? "0" : "1"
    return env
}
