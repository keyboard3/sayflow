import AppKit
import AVFoundation
import ServiceManagement

signal(SIGPIPE, SIG_IGN)
let resources = Bundle.main.resourceURL!
func logState(_ msg:String) {
    let line = "\(ISO8601DateFormatter().string(from:Date())) \(msg)\n"
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/SayFlow.log")
    if !FileManager.default.fileExists(atPath:url.path) { FileManager.default.createFile(atPath:url.path,contents:nil) }
    guard let f = try? FileHandle(forWritingTo:url) else { return }
    defer { try? f.close() }
    _ = try? f.seekToEnd()
    try? f.write(contentsOf:Data(line.utf8))
}
func later(_ seconds:Double, _ block:@escaping ()->Void) {
    DispatchQueue.main.asyncAfter(deadline:.now()+seconds,execute:block)
}
enum Stage { case idle, shortcut, opening, recording, ending }
final class Controller: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
    let menu = NSMenu()
    let info = NSMenuItem()
    let micRow = NSMenuItem()
    let axRow = NSMenuItem()
    let keyboardRow = NSMenuItem()
    var lastPermissions = ""
    let toggle = NSMenuItem()
    let login = NSMenuItem()
    var before = ""
    var watch = DictationWatch()
    var endingStart:TimeInterval?
    var check:DictationCheck?
    var recoveryCheck:DictationCheck?
    var recoveryFingerprint:Int?
    var recoveryTarget: Target? {
        didSet { recoveryFingerprint = nil; recoveryCheck = nil }
    }
    var uncertainSend: (target:Target, draft:String)?
    var ear: Ear?
    var stage = Stage.idle
    var target: Target?
    var sequence = 0
    var sound: NSSound?
    var timer: Timer?
    var ready = false
    var paused = false
    var ownsVoice = false
    func applicationDidFinishLaunching(_ note:Notification) {
        item.menu = menu
        menu.addItem(info)
        menu.addItem(.separator())
        toggle.target = self
        toggle.action = #selector(pause)
        menu.addItem(toggle)
        menu.addItem(micRow)
        menu.addItem(axRow)
        menu.addItem(keyboardRow)
        add("检查权限",#selector(checkPermissions))
        add("取消本轮听写",#selector(cancel))
        let enter = add("Codex 使用 ⌘↩ 发送",#selector(changeEnter))
        enter.state = UserDefaults.standard.bool(forKey:"commandEnter") ? .on : .off
        login.title = "登录时启动"
        login.target = self
        login.action = #selector(toggleLogin)
        menu.addItem(login)
        menu.addItem(.separator())
        add("退出 SayFlow",#selector(quit))
        status("准备中")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        logState("登录项状态 \(SMAppService.mainApp.status.rawValue)")
        authorize()
        timer = Timer.scheduledTimer(withTimeInterval:2,repeats:true) { [weak self] _ in
            self?.refreshPermissions()
        }
    }
    @discardableResult func add(_ name:String,_ action:Selector)->NSMenuItem {
        let entry = NSMenuItem(title:name,action:action,keyEquivalent:"")
        entry.target = self
        menu.addItem(entry)
        return entry
    }
    var authorized:Bool {
        AVCaptureDevice.authorizationStatus(for:.audio) == .authorized &&
            AXIsProcessTrusted() && CGPreflightPostEventAccess()
    }
    @objc func checkPermissions() {
        refreshPermissions()
        if ready && stage == .idle && authorized { status("权限正常 · 监听中") }
    }
    func refreshPermissions() {
        let audio = AVCaptureDevice.authorizationStatus(for:.audio)
        let ax = AXIsProcessTrusted()
        // Avoid caching a negative result before Accessibility is granted.
        let post = ax && CGPreflightPostEventAccess()
        let mic:String
        switch audio {
        case .authorized: mic = "已允许"
        case .notDetermined: mic = "等待选择"
        case .denied: mic = "未允许"
        case .restricted: mic = "受系统限制"
        @unknown default: mic = "未知"
        }
        micRow.title = "麦克风 · " + mic
        axRow.title = "辅助功能 · " + (ax ? "已允许" : "未生效")
        keyboardRow.title = "模拟按键 · " + (!ax ? "待辅助功能开启" : post ? "可用" : "不可用，先重启 SayFlow")
        let summary = [micRow.title,axRow.title,keyboardRow.title].joined(separator:" / ")
        let changed = lastPermissions != summary
        if changed { lastPermissions = summary; logState(summary) }
        if audio != .authorized || !ax || !post {
            let listening = ear != nil
            if listening { stop() }
            if !paused && (changed || listening) {
                status(audio != .authorized ? micRow.title : (!ax ? axRow.title : keyboardRow.title))
            }
            return
        }
        if !paused && ear == nil { start() }
    }
    func authorize() {
        refreshPermissions()
        let mic = AVCaptureDevice.authorizationStatus(for:.audio)
        if mic == .notDetermined {
            AVCaptureDevice.requestAccess(for:.audio) { _ in DispatchQueue.main.async { self.authorize() } }
        } else if mic == .authorized && !AXIsProcessTrusted() {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key:true] as CFDictionary)
        }
    }
    func start() {
        guard ear == nil, !paused, authorized else { return }
        let instance = Ear()
        ear = instance
        instance.onEvent = { [weak self] event in self?.receive(event) }
        do { status("载入本地模型"); try instance.start(resources) }
        catch { stop(); paused = true; status("麦克风启动失败，请恢复监听") }
    }
    func stop() { ear?.stop(); ear = nil; ready = false; cancel() }
    @objc func pause() {
        paused.toggle()
        if paused { stop(); status("已暂停") } else { lastPermissions = ""; refreshPermissions() }
    }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ n:Notification) { stop() }
    @objc func changeEnter(_ sender:NSMenuItem) {
        sender.state = sender.state == .on ? .off : .on
        UserDefaults.standard.set(sender.state == .on,forKey:"commandEnter")
    }
    func setLogin(_ enable:Bool) {
        do {
            if enable { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            UserDefaults.standard.set(enable,forKey:"login")
        } catch { logState("login registration error \((error as NSError).code)") }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        logState("login status \(SMAppService.mainApp.status.rawValue)")
    }
    @objc func toggleLogin() {
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        else { setLogin(login.state != .on) }
    }
    func status(_ msg:String) {
        info.title = msg
        item.button?.title = paused ? "SF Ⅱ" : stage != .idle ? "SF ●" : (ready ? "SF" : "SF …")
        item.button?.toolTip = msg
        toggle.title = paused ? "恢复监听" : "暂停监听"
        logState(msg)
    }
    func receive(_ event:String) {
        if event == "exit" { stop(); paused = true; status("识别进程结束，请恢复监听"); return }
        if event == "dual" { logState("Jarvis + SenseVoice 双引擎已载入"); return }
        if event == "fallback" { logState("Jarvis 不可用 · 仅 SenseVoice"); return }
        if event == "ready" { ready = true; status("待机 · 嘿，贾维斯"); return }
        guard ready, !paused, authorized else { return }
        switch (stage,event) {
        case (.idle, let command) where command.hasPrefix("card_") || command.hasPrefix("bridge_"):
            handleCard(command)
        case (.idle,"wake"): begin()
        case (.idle,"send_draft"):
            sendCurrent()
        case (.idle,"send") where recoveryTarget?.matches() == true:
            sendCurrent(requireSuffix:true)
        case (.idle,"tab"), (.idle,"complete_send"),
             (.idle,"newline"), (.idle,"undo"), (.idle,"select_all"), (.idle,"escape"):
            startShortcut(event)
        case (.recording,"send"), (.recording,"send_draft"):
            end(spoken:event == "send" ? .confirm : .jarvis)
        case (.opening,"send_draft") where ownsVoice && weTypeActive() == true:
            end(spoken:.jarvis)
        case (.recording,"retry"),(.recording,"stop_dictation"),(.recording,"escape"):
            cancel()
        case (_,"cancel") where stage != .idle: cancel()
        default: break
        }
    }
    func tone(_ name:String) {
        if name == "Sent" {
            sound = NSSound(contentsOf:resources.appendingPathComponent("sent.wav"),byReference:false)
        } else {
            sound = NSSound(named:NSSound.Name(name))
        }
        if sound?.play() != true { logState("提示音不可用") }
        else { logState("提示音 " + name) }
    }
    func failShortcut(_ message:String) {
        finish()
        status(message)
        tone("Basso")
    }
    func sendCurrent(requireSuffix:Bool = false) {
        guard let t = Target.capture(), t.matches() else {
            failShortcut("请先聚焦原输入框")
            return
        }
        logState("已识别发送 · 核对当前状态")
        // A manual WeType session may be active even when SayFlow is idle.
        if weTypeActive() == true {
            target = t
            before = ""
            ownsVoice = true
            end()
            return
        }
        guard let text = t.value else { failShortcut("无法读取正文"); return }
        let residual = trailingCommand(text) != nil || SpokenSend.jarvis.suffixStart(text) != nil || SpokenSend.confirm.suffixStart(text) != nil
        if let original = recoveryTarget, residual, original.sameWindowAndRoute(t),
           let plan = KeyboardPolicy.submission(text,before:"",spoken:recoveryCheck?.spoken),
           recoveryCheck?.agrees(plan.body) ?? (recoveryFingerprint == text.hashValue) {
            let spoken = recoveryCheck?.spoken
            check = DictationCheck(plan.body,spoken:spoken)
            target = t
            before = ""
            logState("恢复同一窗口的未发送口令")
            end(spoken:spoken)
            return
        }
        guard !requireSuffix, !residual else {
            failShortcut("请核对残留口令，未发送")
            return
        }
        sequence += 1
        stage = .shortcut
        submitDraft(t,text)
    }
    func startShortcut(_ event:String) {
        sequence += 1
        stage = .shortcut
        logState("识别快捷口令 " + event)
        guard let t = Target.capture(), t.matches(), weTypeActive() != true else {
            failShortcut("未执行 · 请聚焦普通输入框并结束听写")
            return
        }
        let keys:[String:(CGKeyCode,CGEventFlags)] = [
            "newline":(36,.maskShift), "undo":(6,.maskCommand),
            "select_all":(0,.maskCommand), "escape":(53,[]), "tab":(48,[])
        ]
        if let key = keys[event], event != "tab" || t.surface != .codex {
            press(key.0,flags:key.1)
            finish()
            status("已按快捷键 · " + event)
            tone("Pop")
            return
        }
        guard let previous = t.value else { failShortcut("无法核对正文"); return }
        guard t.surface == .codex else {
            failShortcut("补全仅适用于 Codex")
            return
        }
        press(48)
        status(event == "tab" ? "已按 Tab · 仅补全" : "已按 Tab · 等待补全后发送")
        checkCompletion(t, previous, event == "complete_send", 7)
    }
    func checkCompletion(_ t:Target, _ previous:String, _ send:Bool, _ attempts:Int) {
        after(0.12) {
            guard self.ready, self.stage == .shortcut, t.matches() else {
                self.failShortcut("Tab 后焦点已变，未发送")
                return
            }
            if let text = t.value, Target.completionChanged(previous, text) {
                if send {
                    guard Target.canSubmit(t.surface, draft:text, completionOf:previous) else {
                        self.failShortcut("补全没有延续原草稿，未发送")
                        return
                    }
                    self.submitDraft(t, text)
                } else {
                    self.finish()
                    self.status("补全成功 · 未发送")
                    self.tone("Pop")
                }
            } else if attempts > 1 {
                self.checkCompletion(t, previous, send, attempts-1)
            } else {
                self.failShortcut("未检测到补全，未发送")
            }
        }
    }
    func pressSend(_ surface:Surface) {
        let cmd = surface == .codex && UserDefaults.standard.bool(forKey:"commandEnter")
        press(36,flags:cmd ? .maskCommand : [])
    }
    func submitDraft(_ t:Target, _ draft:String) {
        if let pending = uncertainSend, pending.draft == draft, pending.target.matches() {
            failShortcut("上次已按发送键，请手动核对，未重发")
            return
        }
        guard Target.canSubmit(t.surface, draft:draft) else {
            failShortcut("空白或命令草稿，未发送")
            return
        }
        after(0.22) {
            guard self.stage == .shortcut, self.ready, self.authorized,
                  t.value == draft, t.matches(), weTypeActive() != true else {
                self.failShortcut("目标或正文已变化，未发送")
                return
            }
            self.recoveryTarget = nil
            self.uncertainSend = (t,draft)
            self.pressSend(t.surface)
            if let start = self.endingStart {
                logState("结束听写触发至发送键 · " + String(Int((ProcessInfo.processInfo.systemUptime - start)*1000)) + " ms")
            }
            self.status("已按发送键 · " + t.surface.rawValue)
            self.checkCleared(t, 12)
        }
    }
    func checkCleared(_ t:Target, _ remaining:Int) {
        after(0.15) {
            if t.clearedAfterSend() {
                self.uncertainSend = nil
                self.finish()
                self.status("发送后输入框已清空 · " + t.surface.rawValue)
                self.tone("Sent")
            } else if remaining > 1 {
                self.checkCleared(t, remaining-1)
            } else {
                self.failShortcut("已按发送键，未能确认，请查看原聊天")
            }
        }
    }
    func after(_ seconds:Double,_ block:@escaping ()->Void) {
        let token = sequence
        later(seconds) { [weak self] in if self?.sequence == token { block() } }
    }
    func begin() {
        guard let t = Target.capture(), let initial = t.value, t.matches(),
              weTypeActive() == false else {
            failShortcut("请聚焦可读的普通输入框并结束已有听写")
            return
        }
        sequence += 1
        stage = .opening
        target = t
        recoveryTarget = nil
        before = initial
        status("原地听写 · " + t.surface.rawValue)
        sound = NSSound(contentsOf:resources.appendingPathComponent("models/ready.wav"),byReference:false)
        sound?.play()
        after(max(0.75,(sound?.duration ?? 0)+0.15)) {
            guard self.authorized, t.matches(), t.value == initial, weTypeActive() == false else {
                self.failShortcut("焦点或正文改变，未开始")
                return
            }
            press(58)
            self.ownsVoice = true
            self.awaitVoice(t,12)
        }
    }
    func awaitVoice(_ t:Target,_ remaining:Int) {
        if weTypeActive() == true {
            watch = DictationWatch()
            stage = .recording
            status("微信原地收音中")
            monitor(t)
            after(120) { if self.stage == .recording { self.cancel() } }
        } else if remaining > 0 {
            after(0.16) { self.awaitVoice(t,remaining-1) }
        } else {
            ownsVoice = false
            failShortcut("微信未开始收音")
        }
    }
    func monitor(_ t:Target) {
        after(0.35) {
            guard self.stage == .recording else { return }
            guard t.matches(), self.authorized else {
                self.stopVoice()
                self.failShortcut("焦点改变，停止听写 · 未发送")
                return
            }
            let raw = t.value
            switch self.watch.sample(raw,before:self.before,active:weTypeActive(),now:ProcessInfo.processInfo.systemUptime) {
            case .wait: self.monitor(t)
            case .send:
                guard let raw, t.matches(), t.value == raw else {
                    self.stopVoice()
                    self.failShortcut("原框发生变化，未发送")
                    return
                }
                logState("微信末尾口令稳定 · 触发收音结束")
                self.end()
            case .stopped:
                self.ownsVoice = false
                self.recoveryTarget = t
                self.recoveryFingerprint = t.value?.hashValue
                self.finish()
                self.status("听写已结束，文字保留在原处")
                return
            }
        }
    }
    func stopVoice() {
        if ownsVoice && weTypeActive() == true { press(58) }
        ownsVoice = false
    }
    func end(spoken:SpokenSend? = nil) {
        sequence += 1
        endingStart = ProcessInfo.processInfo.systemUptime
        stage = .ending
        stopVoice()
        guard let t = target, t.matches() else { failShortcut("焦点改变，未发送"); return }
        recoveryTarget = t
        recoveryCheck = check
        status("已识别发送 · 停止听写并核对末尾口令")
        settle(t,42,nil,spoken:spoken)
    }
    func settle(_ t:Target,_ attempts:Int,_ previous:String?,_ stable:Int = 0, spoken:SpokenSend?) {
        after(0.10) {
            guard self.authorized, t.matches() else {
                self.failShortcut("原输入框失焦，未发送")
                return
            }
            let raw = t.value
            let stopped = weTypeActive() == false
            guard attempts > 0 else {
                self.failShortcut(stopped ? "未核实末尾口令，请检查原框" : "微信仍在收音或状态未知，未发送")
                return
            }
            let samples = stopped && previous == raw ? stable + 1 : 0
            if stopped, let raw, samples >= 3,
               let plan = KeyboardPolicy.submission(raw,before:self.before,spoken:spoken) {
                // Recovery already has a pinned draft. Only live dictation may
                // adopt a revised, stable transcript before the first deletion.
                if self.check == nil {
                    self.check = DictationCheck(plan.body,spoken:spoken,live:true)
                }
                guard self.check?.acceptStableBody(plan.body) == true else {
                    self.failShortcut("恢复时草稿已变，未发送")
                    return
                }
                self.recoveryCheck = self.check
                self.recoveryFingerprint = raw.hashValue
                self.removeCommand(t,raw,plan.body,plan.suffix)
            } else {
                self.settle(t,attempts-1,stopped ? raw : nil,samples,spoken:spoken)
            }
        }
    }
    func recheck(_ t:Target) {
        guard t.matches(), authorized, weTypeActive() == false, check?.retry() == true else {
            failShortcut("选区或正文持续变化，未发送")
            return
        }
        logState("重新读取正文并定位末尾口令")
        settle(t,10,nil,spoken:check?.spoken)
    }
    func removeCommand(_ t:Target,_ raw:String,_ body:String,_ suffix:String) {
        guard t.matches(), t.value == raw else { recheck(t); return }
        if (t.surface == .codex || t.surface == .feishu) && t.selectedRange?.length == 0 {
            // Chromium editors can re-render when their AX selection is set.
            // Select from the caret and verify the actual suffix before deleting.
            for _ in suffix {
                guard t.matches() else { failShortcut("选区焦点改变，未发送"); return }
                press(123,flags:.maskShift)
            }
        } else {
            _ = t.markSuffix(suffix)
        }
        verifySuffix(t,raw,body,suffix,attempt:0)
    }
    func verifySuffix(_ t:Target,_ raw:String,_ body:String,_ suffix:String,attempt:Int) {
        after(attempt == 0 ? 0.10 : 0.18) {
            guard self.authorized, t.matches() else {
                self.failShortcut("选区核验时焦点已变")
                return
            }
            guard t.value == raw else {
                if attempt < 2 {
                    self.verifySuffix(t,raw,body,suffix,attempt:attempt+1)
                } else {
                    self.recheck(t)
                }
                return
            }
            guard weTypeActive() == false else {
                self.failShortcut("微信收音未停止，未发送")
                return
            }
            if !t.suffixSelected(suffix) {
                if attempt == 0 {
                    self.verifySuffix(t,raw,body,suffix,attempt:1)
                    return
                }
                if attempt == 1 && (t.surface == .codex || t.surface == .feishu) && t.partiallySelected(suffix) {
                    guard t.matches(), t.value == raw else {
                        self.recheck(t)
                        return
                    }
                    logState(t.surface.rawValue + " 末尾口令部分选中 · 重新定位完整选区")
                    if (t.surface == .feishu || !t.markSuffix(suffix)), let part = t.selection, !part.isEmpty,
                       suffix.hasSuffix(part), part.count < suffix.count {
                        for _ in 0..<(suffix.count - part.count) {
                            guard t.matches() else { self.failShortcut("选区焦点改变，未发送"); return }
                            press(123,flags:.maskShift)
                        }
                    }
                    self.verifySuffix(t,raw,body,suffix,attempt:2)
                    return
                }
                if attempt == 1 && (t.selectedRange?.length == 0 || (t.selectedRange == nil && t.selection == "")) {
                    for _ in suffix {
                        guard t.matches() else { self.failShortcut("焦点改变，未发送"); return }
                        press(123,flags:.maskShift)
                    }
                    self.verifySuffix(t,raw,body,suffix,attempt:2)
                    return
                }
                self.failShortcut("无法核对末尾口令选区，未删除或发送")
                return
            }
            guard t.matches(), t.value == raw else { self.recheck(t); return }
            press(51)
            self.awaitDeletion(t,body,remaining:6)
        }
    }
    func awaitDeletion(_ t:Target,_ body:String,remaining:Int) {
        after(0.10) {
            guard self.authorized, t.matches(), weTypeActive() == false else {
                self.failShortcut("删除口令后目标或收音状态变化，未发送")
                return
            }
            guard let current = t.value, current == body || self.check?.agrees(current) == true else {
                if remaining > 0 {
                    self.awaitDeletion(t,body,remaining:remaining-1)
                } else {
                    self.failShortcut("正文不一致，未发送")
                }
                return
            }
            self.stage = .shortcut
            self.submitDraft(t,current)
        }
    }
    func finish() {
        sequence += 1
        stage = .idle
        target = nil
        check = nil
        endingStart = nil
        watch = DictationWatch()
        before = ""
        item.button?.title = ready ? "SF" : "SF …"
    }
    @objc func cancel() {
        recoveryTarget = nil
        stopVoice()
        finish()
        status("已停止 · 原框文字保留")
    }
}
let app = NSApplication.shared
let controller = Controller()
app.setActivationPolicy(.accessory)
app.delegate = controller
app.run()

extension Controller {
    func handleCard(_ command:String) {
        sequence += 1
        stage = .shortcut
        status("卡片口令 · " + command)
        let bridge = command.hasPrefix("bridge_")
        if bridge && Bundle.main.object(forInfoDictionaryKey:"SayFlowBridge") as? Bool != true {
            failShortcut("构建时未启用 Hermes 接续审批")
            return
        }
        let result = bridge ? runBridgeCommand(command) : runCardCommand(command)
        finish()
        status(result.message)
        tone(result.ok ? "Pop" : "Basso")
    }
}
