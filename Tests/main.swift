import Foundation

// All fixtures are local. PAC fixtures use literal results and do not query DNS.
var count = 0
func expect(_ label: String, _ ok: @autoclosure () throws -> Bool) throws {
    guard try ok() else { throw Problem("Failed: " + label) }
    count += 1
    print("ok", count, label)
}
func suite() throws {
    let manual: Dict = ["HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": 8181]
    let socks: Dict = ["SOCKSEnable": 1, "SOCKSProxy": "localhost", "SOCKSPort": 9090]
    let http = Route(kind: .http, host: "127.0.0.1", port: 8181)
    let s5 = Route(kind: .socks, host: "localhost", port: 9090)
    let base = Settings(p: manual)
    try expect("direct", Settings(p: [:]).list(modelURL) == [.direct])
    try expect("HTTPS CONNECT", base.list(cloudURL).first == http)
    let disabled = Settings(p: ["HTTPSEnable": 0, "HTTPSProxy": "127.0.0.1", "HTTPSPort": 8181])
    try expect("disabled entries ignored", disabled.list(modelURL) == [.direct])
    let httpOnly = Settings(p: ["HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": 8181])
    try expect("HTTP only", httpOnly.list(modelURL).first == http)
    try expect("SOCKS only", Settings(p: socks).list(modelURL).first == s5)
    let combined = Settings(p: manual.merging(socks) { _, rhs in rhs })
    try expect("ordered fallback", combined.list(modelURL) == [http, s5])
    var exceptions = manual
    exceptions["ExceptionsList"] = ["chatgpt.com"]
    let excepted = Settings(p: exceptions)
    try expect("per-host exception", excepted.list(modelURL) == [.direct])
    try expect("cloud still proxied", excepted.list(cloudURL).first == http)
    let v6 = Route.proxy(.http, "[::1]", 1234)
    try expect("IPv6 brackets", v6?.address == "[::1]:1234")
    try expect("reject incorrect port", Route.proxy(.http, "test.invalid", 65536) == nil)
    try expect("reject userinfo", Route.proxy(.http, "user@test.invalid", 8888) == nil)
    try expect("reject path", Route.proxy(.http, "test.invalid/path", 8888) == nil)
    let directEnv = try launchEnv(disabled, Plan(model: .direct, cloud: .direct, pac: false), nil)
    try expect("discard stale settings", directEnv["HTTPS_PROXY"] == "" && directEnv["all_proxy"] == "")
    let manualEnv = try launchEnv(base, Plan(model: http, cloud: http, pac: false), nil)
    try expect(
        "manual launch",
        manualEnv["HTTPS_PROXY"] == "http://127.0.0.1:8181" && manualEnv["NODE_USE_ENV_PROXY"] == "1")
    try expect("loopback exceptions", manualEnv["NO_PROXY"]?.contains("127.0.0.1") == true)
    try expect("mixed routes use adapter", Plan(model: .direct, cloud: http, pac: false).bridge)
    try expect("SOCKS uses adapter", Plan(model: s5, cloud: s5, pac: false).bridge)
    try expect(
        "SOCKS without adapter fails",
        (try? launchEnv(combined, Plan(model: s5, cloud: s5, pac: false), nil)) == nil)
    let script = """
        function FindProxyForURL(url, host) {
            if (host === 'chatgpt.com') return 'PROXY 127.0.0.1:8181; SOCKS localhost:9090';
            return 'DIRECT';
        }
        """
    let pac = Settings(p: ["ProxyAutoConfigEnable": 1, "ProxyAutoConfigJavaScript": script])
    try expect("PAC returns only its own fallback chain", pac.list(modelURL) == [http, s5])
    try expect("PAC direct", pac.list(cloudURL) == [.direct])
    print("Passed", count, "checks")
}
do { try suite() } catch {
    print(error.localizedDescription)
    exit(1)
}
