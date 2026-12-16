import Darwin
import Foundation
import Network

// Local adapter for PAC or SOCKS. No interception of TLS or logging of requests.
private let relayQueue = DispatchQueue(label: "local.codex.adapter")
private let jobs = DispatchQueue(label: "local.codex.pac", qos: .userInitiated)
private var clients = [ObjectIdentifier: Tunnel]()
private final class Tunnel {
    let inbound: NWConnection
    var outbound: NWConnection?
    let plan: Plan
    let credential: String
    var header = Data()
    var closed = false
    var connected = false
    init(_ c: NWConnection, plan: Plan, credential: String) {
        inbound = c
        self.plan = plan
        self.credential = credential
    }
    func start() {
        clients[ObjectIdentifier(self)] = self
        inbound.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed: self?.stop()
            default: break
            }
        }
        inbound.start(queue: relayQueue)
        relayQueue.asyncAfter(deadline: .now() + 16) { [weak self] in
            if self?.connected == false { self?.stop() }
        }
        readHead()
    }
    func stop() {
        if closed { return }
        closed = true
        inbound.cancel()
        outbound?.cancel()
        clients.removeValue(forKey: ObjectIdentifier(self))
    }
    func reject(_ code: String) {
        inbound.send(
            content: Data("HTTP/1.1 \(code)\r\nConnection: close\r\nContent-Length: 0\r\n\r\n".utf8),
            completion: .contentProcessed { [weak self] _ in self?.stop() })
    }
    func readHead() {
        inbound.receive(minimumIncompleteLength: 1, maximumLength: 8192) {
            [weak self] data, _, complete, err in
            guard let self = self, !self.closed else { return }
            guard err == nil, !complete, let data = data, self.header.count + data.count <= 16384 else {
                self.stop()
                return
            }
            self.header.append(data)
            guard let range = self.header.range(of: Data("\r\n\r\n".utf8)) else {
                self.readHead()
                return
            }
            let lines = String(decoding: self.header[..<range.lowerBound], as: UTF8.self).components(
                separatedBy: "\r\n")
            let parts = lines[0].split(separator: " ")
            guard parts.count == 3, parts[0] == "CONNECT", parts[1].hasSuffix(":443"),
                lines.contains(where: { line in
                    let fields = line.split(separator: ":", maxSplits: 1)
                    return fields.count == 2 && fields[0].lowercased() == "proxy-authorization"
                        && fields[1].trimmingCharacters(in: .whitespaces) == "Basic " + self.credential
                })
            else {
                self.reject("403 Forbidden")
                return
            }
            let host = String(parts[1].dropLast(4)).lowercased()
            guard host.count < 254, host.contains("."), !host.hasSuffix(".local"),
                !host.hasSuffix(".localhost"),
                host.range(of: "^[a-z0-9][a-z0-9.-]*[a-z]$", options: .regularExpression) != nil,
                !host.contains(".."),
                let url = URL(string: "https://" + host + "/")
            else {
                self.reject("403 Forbidden")
                return
            }
            self.header = Data(self.header[range.upperBound...])
            if host == modelURL.host {
                self.connect(host, [self.plan.model])
                return
            }
            if host == cloudURL.host {
                self.connect(host, [self.plan.cloud])
                return
            }
            jobs.async { [weak self] in
                let policies = (try? Settings.current().list(url)) ?? []
                relayQueue.async { [weak self] in self?.connect(host, policies) }
            }
        }
    }
    func connect(_ host: String, _ routes: [Route]) {
        if closed { return }
        guard let r = routes.first else {
            reject("502 Bad Gateway")
            return
        }
        let parameters = NWParameters.tcp
        if r.kind != .direct {
            guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: r.port)), r.port > 0, r.port <= 65535
            else {
                stop()
                return
            }
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(r.host), port: port)
            var proxy =
                r.kind == .socks
                ? ProxyConfiguration(socksv5Proxy: endpoint) : ProxyConfiguration(httpCONNECTProxy: endpoint)
            proxy.allowFailover = false
            let ctx = NWParameters.PrivacyContext(description: "Codex system proxy")
            ctx.proxyConfigurations = [proxy]
            parameters.setPrivacyContext(ctx)
        }
        let remote = NWConnection(host: NWEndpoint.Host(host), port: .https, using: parameters)
        outbound = remote
        remote.stateUpdateHandler = { [weak self, weak remote] state in
            guard let self = self, let remote = remote, remote === self.outbound, !self.closed else { return }
            switch state {
            case .ready:
                guard !self.connected else { return }
                self.connected = true
                self.inbound.send(
                    content: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8),
                    completion: .contentProcessed { [weak self] err in
                        guard let self = self, err == nil else {
                            self?.stop()
                            return
                        }
                        if !self.header.isEmpty { remote.send(content: self.header, completion: .idempotent) }
                        self.header.removeAll()
                        self.pipe(self.inbound, remote)
                        self.pipe(remote, self.inbound)
                    })
            case .waiting, .failed, .cancelled:
                if self.connected {
                    self.stop()
                } else {
                    self.outbound = nil
                    remote.cancel()
                    self.connect(host, Array(routes.dropFirst()))
                }
            default: break
            }
        }
        remote.start(queue: relayQueue)
    }
    func pipe(_ a: NWConnection, _ b: NWConnection) {
        if closed { return }
        a.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self = self, !self.closed else { return }
            guard let data = data, !data.isEmpty else {
                self.stop()
                return
            }
            b.send(
                content: data,
                completion: .contentProcessed { [weak self] sendError in
                    if done || err != nil || sendError != nil { self?.stop() } else { self?.pipe(a, b) }
                })
        }
    }
}
private var localServer: NWListener?
func bridgeMain() -> Never {
    guard let line = readLine(), let plan = try? JSONDecoder().decode(Plan.self, from: Data(line.utf8)),
        let secret = readLine(), UUID(uuidString: secret) != nil
    else { exit(2) }
    let auth = Data(("codex:" + secret).utf8).base64EncodedString()
    let p = NWParameters.tcp
    p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    guard let server = try? NWListener(using: p) else { exit(3) }
    localServer = server
    server.newConnectionHandler = { conn in
        guard case .hostPort(let host, _) = conn.endpoint, host.debugDescription.hasPrefix("127.0.0.1"),
            clients.count < 180
        else {
            conn.cancel()
            return
        }
        Tunnel(conn, plan: plan, credential: auth).start()
    }
    var announced = false
    server.stateUpdateHandler = { state in
        switch state {
        case .ready:
            guard !announced, let port = server.port else { return }
            announced = true
            print(port.rawValue)
            fflush(stdout)
        case .failed, .cancelled: exit(4)
        default: break
        }
    }
    server.start(queue: relayQueue)
    relayQueue.asyncAfter(deadline: .now() + 5) { if !announced { exit(5) } }
    DispatchQueue.global().async {
        guard let input = readLine(), let pid = Int32(input), pid > 1 else { exit(0) }
        while kill(pid, 0) == 0 { sleep(2) }
        exit(0)
    }
    dispatchMain()
}

final class Adapter {
    let child = Process(), channel = Pipe()
    var detached = false
    private(set) var url = ""
    init(_ plan: Plan) throws {
        let output = Pipe()
        let secret = UUID().uuidString
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        child.arguments = ["--internal-adapter"]
        child.standardInput = channel
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        try child.run()
        let body = try JSONEncoder().encode(plan) + Data(("\n" + secret + "\n").utf8)
        try channel.fileHandleForWriting.write(contentsOf: body)
        let reply = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = UInt16(reply), port > 0 else { throw Problem("无法启动本机 SOCKS 或 PAC 适配服务。") }
        url = "http://codex:" + secret + "@127.0.0.1:" + String(port)
    }
    func attach(to pid: Int32) throws {
        try channel.fileHandleForWriting.write(contentsOf: Data("\(pid)\n".utf8))
        detached = true
        try? channel.fileHandleForWriting.close()
    }
    deinit {
        if !detached {
            try? channel.fileHandleForWriting.close()
            if child.isRunning { child.terminate() }
        }
    }
}
