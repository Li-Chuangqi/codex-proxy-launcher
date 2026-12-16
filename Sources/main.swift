import AppKit
import Foundation

signal(SIGPIPE, SIG_IGN)
if CommandLine.arguments.contains("--internal-adapter") { bridgeMain() }
if cli {
    do {
        let prepared = try prepare { _, _ in }
        print("Ready:", prepared.current(), "App:", prepared.product.path)
        if let r = running(), let date = r.launchDate { print("Current session:", cloudState(since: date)) }
        withExtendedLifetime(prepared) {}
        exit(0)
    } catch {
        print(error.localizedDescription)
        exit(1)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.activate(ignoringOtherApps: true)
final class Panel: NSObject, NSWindowDelegate {
    let win = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 470, height: 346),
        styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
    let headline = NSTextField(labelWithString: "正在检查连接")
    let note = NSTextField(wrappingLabelWithString: "根据 macOS 网络设置选择连接方式")
    let route = NSTextField(labelWithString: "读取中…")
    let foot = NSTextField(wrappingLabelWithString: "仅对本次启动的 ChatGPT 和 Codex 生效")
    let mainButton = NSButton(title: "取消", target: nil, action: nil)
    let secondary = NSButton(title: "重新检测", target: nil, action: nil)
    let spinner = NSProgressIndicator(frame: NSRect(x: 408, y: 268, width: 26, height: 26))
    var icons = [NSImageView]()
    var result: Prepared?
    var busy = false

    func windowWillClose(_ notification: Notification) { app.terminate(nil) }
    func layout() {
        win.delegate = self
        win.isReleasedWhenClosed = false
        win.title = "Codex 代理启动器"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        let parent = win.contentView!
        func text(
            _ field: NSTextField, _ rect: NSRect, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor
        ) {
            field.frame = rect
            field.font = .systemFont(ofSize: size, weight: weight)
            field.textColor = color
            parent.addSubview(field)
        }
        let icon = NSImageView(frame: NSRect(x: 22, y: 248, width: 65, height: 65))
        icon.image = NSApp.applicationIconImage
        parent.addSubview(icon)
        text(headline, NSRect(x: 96, y: 279, width: 301, height: 27), 20, .semibold, .labelColor)
        text(note, NSRect(x: 97, y: 243, width: 308, height: 33), 12.5, .regular, .secondaryLabelColor)
        note.maximumNumberOfLines = 2
        spinner.style = .spinning
        spinner.isDisplayedWhenStopped = false
        parent.addSubview(spinner)
        let box = NSBox(frame: NSRect(x: 27, y: 91, width: 416, height: 141))
        box.boxType = .custom
        box.cornerRadius = 13
        box.borderWidth = 1
        box.borderColor = .separatorColor
        box.fillColor = .controlBackgroundColor
        parent.addSubview(box)
        for (i, s) in ["系统代理", "ChatGPT 云端", "Codex 对话"].enumerated() {
            let y = 198 - CGFloat(i) * 44
            let image = NSImageView(frame: NSRect(x: 43, y: y - 1, width: 19, height: 19))
            parent.addSubview(image)
            icons.append(image)
            text(
                NSTextField(labelWithString: s), NSRect(x: 71, y: y - 1, width: 125, height: 20), 13, .medium,
                .labelColor)
            if i == 0 {
                text(
                    route, NSRect(x: 163, y: y - 9, width: 260, height: 35), 12, .regular,
                    .secondaryLabelColor)
                route.alignment = .right
                route.maximumNumberOfLines = 2
                route.lineBreakMode = .byTruncatingMiddle
            } else {
                let state = NSTextField(labelWithString: "等待检测")
                state.tag = 100 + i
                text(state, NSRect(x: 187, y: y, width: 236, height: 18), 12, .regular, .secondaryLabelColor)
                state.alignment = .right
            }
            if i < 2 {
                let separator = NSBox(frame: NSRect(x: 44, y: y - 14, width: 381, height: 1))
                separator.boxType = .separator
                parent.addSubview(separator)
            }
        }
        text(foot, NSRect(x: 28, y: 40, width: 410, height: 37), 12, .regular, .secondaryLabelColor)
        foot.maximumNumberOfLines = 2
        for b in [mainButton, secondary] {
            b.bezelStyle = .rounded
            b.target = self
            parent.addSubview(b)
        }
        win.center()
        win.makeKeyAndOrderFront(nil)
    }
    func controls(_ title: String, _ action: Selector, alternative: String? = nil, other: Selector? = nil) {
        mainButton.title = title
        mainButton.action = action
        mainButton.sizeToFit()
        var size = mainButton.frame.size
        size.width = max(95, size.width + 6)
        mainButton.setFrameSize(size)
        mainButton.setFrameOrigin(NSPoint(x: 449 - size.width, y: 11))
        mainButton.keyEquivalent = (action == #selector(restart) || action == #selector(quit)) ? "" : "\r"
        secondary.isHidden = alternative == nil
        if let name = alternative {
            secondary.title = name
            secondary.action = other
            secondary.sizeToFit()
            secondary.setFrameOrigin(NSPoint(x: mainButton.frame.minX - secondary.frame.width - 9, y: 11))
        }
    }
    func stage(_ n: Int, _ value: String) {
        for i in 0..<3 {
            let ready = i < n
            icons[i].image = NSImage(
                systemSymbolName: ready ? "checkmark.circle.fill" : (i == n ? "ellipsis.circle" : "circle"),
                accessibilityDescription: ready ? "通过" : "待检测")
            icons[i].contentTintColor =
                ready ? .systemGreen : (i == n ? .controlAccentColor : .tertiaryLabelColor)
            if i > 0, let status = win.contentView!.viewWithTag(100 + i) as? NSTextField {
                status.stringValue = ready ? (i == 1 ? "服务可达" : "WebSocket 已连接") : (i == n ? "正在检测…" : "等待检测")
            }
        }
        if n == 0 {
            note.stringValue = value
            route.frame = NSRect(x: 163, y: 198, width: 260, height: 18)
            route.stringValue = "读取中…"
        } else {
            note.stringValue = n < 3 ? "正在验证系统提供的连接方式" : "两项网络检查均已通过"
            route.frame = NSRect(
                x: 163, y: value.contains("\n") ? 189 : 198, width: 260,
                height: value.contains("\n") ? 35 : 18)
            route.stringValue = value
            route.toolTip = value
        }
    }
    @objc func quit() { app.terminate(nil) }
    @objc func check() {
        if busy { return }
        busy = true
        result = nil
        headline.stringValue = "正在检查连接"
        foot.stringValue = "仅对本次启动的 ChatGPT 和 Codex 生效"
        spinner.startAnimation(nil)
        controls("取消", #selector(quit))
        stage(0, "正在读取 macOS 代理设置…")
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let ready = try prepare { n, v in DispatchQueue.main.async { self.stage(n, v) } }
                DispatchQueue.main.async { self.ready(ready) }
            } catch {
                DispatchQueue.main.async { self.problem(error.localizedDescription) }
            }
        }
    }
    func problem(_ msg: String) {
        busy = false
        result = nil
        for i in 1...2 {
            if let status = win.contentView!.viewWithTag(100 + i) as? NSTextField,
                status.stringValue == "正在检测…"
            {
                status.stringValue = "未通过"
                icons[i].image = NSImage(
                    systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: "未通过")
                icons[i].contentTintColor = .systemOrange
            }
        }
        spinner.stopAnimation(nil)
        headline.stringValue = "连接检查未完成"
        note.stringValue = "当前系统代理保持不变"
        foot.stringValue = msg.components(separatedBy: "\n").first ?? msg
        foot.toolTip = msg
        controls("重新检测", #selector(check), alternative: "关闭", other: #selector(quit))
    }
    func ready(_ value: Prepared) {
        busy = false
        result = value
        spinner.stopAnimation(nil)
        headline.stringValue = "连接已就绪"
        if let active = running() {
            let preferences = UserDefaults.standard
            let same =
                preferences.string(forKey: "lastRoute") == value.fingerprint
                && preferences.integer(forKey: "lastPID") == Int(active.processIdentifier)
            let state = active.launchDate.map { cloudState(since: $0) } ?? "unknown"
            if same && state == "connected" {
                activate()
                return
            }
            note.stringValue = state == "connected" ? "当前 ChatGPT 的云端连接正常" : "ChatGPT 已在运行"
            foot.stringValue = "要应用本次检测到的代理，请先保存工作，再选择重启。"
            controls("返回 ChatGPT", #selector(activate), alternative: "应用设置并重启…", other: #selector(restart))
        } else {
            launch()
        }
    }
    @objc func activate() {
        if let a = running() {
            a.activate(options: [])
            quit()
        } else {
            launch()
        }
    }
    @objc func restart() {
        guard !busy, let r = result, r.current() else {
            check()
            return
        }
        guard let original = running() else {
            launch()
            return
        }
        let a = NSAlert()
        a.messageText = "应用代理设置并重启 ChatGPT？"
        a.informativeText = "\(r.plan.summary)\n\n正在运行的任务可能中断，请先保存工作。启动器只会请求正常退出。"
        a.addButton(withTitle: "取消")
        a.addButton(withTitle: "退出并重新打开")
        guard a.runModal() == .alertSecondButtonReturn else { return }
        guard r.current() else {
            check()
            return
        }
        busy = true
        headline.stringValue = "正在等待 ChatGPT 退出"
        note.stringValue = "如有保存提示，请先处理"
        spinner.startAnimation(nil)
        secondary.isHidden = true
        mainButton.isHidden = true
        guard original.terminate() else {
            mainButton.isHidden = false
            problem("ChatGPT 拒绝退出，当前任务已保留。")
            return
        }
        let deadline = Date().addingTimeInterval(55)
        func waitForExit() {
            if original.isTerminated && running() == nil {
                self.launch()
                return
            }
            if Date() > deadline {
                self.mainButton.isHidden = false
                self.problem("ChatGPT 尚未退出。请结束未完成的任务后重试。")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: waitForExit)
        }
        waitForExit()
    }
    func launch() {
        mainButton.isHidden = false
        guard let ready = result, ready.current(), running() == nil else {
            busy = false
            check()
            return
        }
        busy = true
        headline.stringValue = "正在打开 ChatGPT"
        note.stringValue = "正在核实启动后的云端连接…"
        foot.stringValue = ready.plan.bridge ? "本机适配进程会在 ChatGPT 退出后自动停止。" : "检测完成后，启动器将自动退出。"
        spinner.startAnimation(nil)
        secondary.isHidden = true
        mainButton.isHidden = true
        let start = Date()
        let opts = NSWorkspace.OpenConfiguration()
        opts.environment = ready.env
        opts.activates = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: ready.product.path), configuration: opts)
        { product, err in
            DispatchQueue.main.async {
                self.mainButton.isHidden = false
                guard let active = product, err == nil else {
                    self.problem(err?.localizedDescription ?? "ChatGPT 启动失败。")
                    return
                }
                do { try ready.adapter?.attach(to: active.processIdentifier) } catch {
                    self.problem("适配进程未能连接，请重新检测。")
                    return
                }
                self.controls("关闭检查", #selector(self.quit))
                UserDefaults.standard.set(ready.fingerprint, forKey: "lastRoute")
                UserDefaults.standard.set(Int(active.processIdentifier), forKey: "lastPID")
                DispatchQueue.global(qos: .utility).async {
                    var state = "unknown"
                    for _ in 0..<24 {
                        Thread.sleep(forTimeInterval: 1)
                        state = cloudState(since: start)
                        if state == "connected" { break }
                    }
                    let outcome = state
                    DispatchQueue.main.async {
                        if outcome == "connected" {
                            self.quit()
                            return
                        }
                        self.spinner.stopAnimation(nil)
                        self.headline.stringValue = "ChatGPT 已启动"
                        self.note.stringValue = outcome == "error" ? "云端仍在重试，请检查节点和登录状态。" : "尚未从日志确认登录后的云端连接。"
                        self.foot.stringValue = "启动前的 Codex 握手已通过。可继续使用当前窗口。"
                        self.busy = false
                        self.controls(
                            "返回 ChatGPT", #selector(self.activate), alternative: "重新检测",
                            other: #selector(self.check))
                        self.win.makeKeyAndOrderFront(nil)
                    }
                }
            }
        }
    }
}
let panel = Panel()
panel.layout()
DispatchQueue.main.async { panel.check() }
app.run()
