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
    let toggle = NSMenuItem()
    let login = NSMenuItem()
    var before = ""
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
        add("检查权限",#selector(authorize))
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
            guard let self, !self.paused else { return }
            if self.ear == nil && self.authorized { self.start() }
        }
    }
    @discardableResult func add(_ name:String,_ action:Selector)->NSMenuItem {
        let entry = NSMenuItem(title:name,action:action,keyEquivalent:"")
        entry.target = self
        menu.addItem(entry)
        return entry
    }
    var authorized:Bool { AVCaptureDevice.authorizationStatus(for:.audio) == .authorized && AXIsProcessTrusted() && CGPreflightPostEventAccess() }
    @objc func authorize() {
        if AVCaptureDevice.authorizationStatus(for:.audio) == .notDetermined {
            status("等待麦克风授权")
            AVCaptureDevice.requestAccess(for:.audio) { _ in DispatchQueue.main.async { self.authorize() } }
            return
        }
        if !AXIsProcessTrusted() {
            status("等待辅助功能授权")
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key:true] as CFDictionary)
        }
        if authorized { start() }
        else { status("请检查麦克风和辅助功能权限") }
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
        if paused { stop(); status("已暂停") } else { authorize() }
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
        if event == "ready" { ready = true; status("待机 · 嘿，贾维斯"); return }
        guard ready, !paused, authorized else { return }
        switch (stage,event) {
        case (.idle, let command) where command.hasPrefix("card_"):
            handleCard(command)
        case (.idle,"wake"): begin()
        case (.idle,"tab"), (.idle,"complete_send"), (.idle,"send_draft"),
             (.idle,"newline"), (.idle,"undo"), (.idle,"select_all"), (.idle,"escape"):
            startShortcut(event)
        case (.recording,"send"): end()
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
        if event == "send_draft" {
            submitDraft(t, previous)
            return
        }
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
        guard Target.canSubmit(t.surface, draft:draft) else {
            failShortcut("空白或命令草稿，未发送")
            return
        }
        after(0.22) {
            guard self.stage == .shortcut, self.ready, self.authorized,
                  t.value == draft, t.matches() else {
                self.failShortcut("目标或正文已变化，未发送")
                return
            }
            self.pressSend(t.surface)
            self.status("已按发送键 · " + t.surface.rawValue)
            self.checkCleared(t, 12)
        }
    }
    func checkCleared(_ t:Target, _ remaining:Int) {
        after(0.15) {
            if t.clearedAfterSend() {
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
            if weTypeActive() == false {
                self.ownsVoice = false
                self.finish()
                self.status("听写已结束，文字保留在原处")
                return
            }
            self.monitor(t)
        }
    }
    func stopVoice() {
        if ownsVoice && weTypeActive() == true { press(58) }
        ownsVoice = false
    }
    func end() {
        sequence += 1
        stage = .ending
        stopVoice()
        guard let t = target, t.matches() else { failShortcut("焦点改变，未发送"); return }
        status("已识别确认发送 · 核对原文")
        settle(t,20,nil)
    }
    func settle(_ t:Target,_ attempts:Int,_ previous:String?) {
        after(0.24) {
            guard self.authorized, t.matches(), attempts > 0 else {
                self.failShortcut("焦点或口令无法确认，未发送")
                return
            }
            let raw = t.value
            if weTypeActive() == false, let raw, previous == raw,
               let plan = KeyboardPolicy.submission(raw,before:self.before) {
                self.removeCommand(t,raw,plan.body,plan.suffix)
            } else {
                self.settle(t,attempts-1,raw)
            }
        }
    }
    func removeCommand(_ t:Target,_ raw:String,_ body:String,_ suffix:String) {
        guard t.matches(), t.value == raw else { failShortcut("正文已变，未发送"); return }
        _ = t.markSuffix(suffix)
        verifySuffix(t,raw,body,suffix,attempt:0)
    }
    func verifySuffix(_ t:Target,_ raw:String,_ body:String,_ suffix:String,attempt:Int) {
        after(0.18) {
            guard self.authorized, t.matches(), t.value == raw, weTypeActive() == false else {
                self.failShortcut("选区核验时焦点、内容或收音状态已变")
                return
            }
            if !t.suffixSelected(suffix) {
                if attempt == 0 {
                    self.verifySuffix(t,raw,body,suffix,attempt:1)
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
            press(51)
            self.after(0.3) {
                guard t.matches(), t.value == body else {
                    self.failShortcut("正文不一致，未发送")
                    return
                }
                self.stage = .shortcut
                self.submitDraft(t,body)
            }
        }
    }
    func finish() {
        sequence += 1
        stage = .idle
        target = nil
        before = ""
        item.button?.title = ready ? "SF" : "SF …"
    }
    @objc func cancel() {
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
        let result = runCardCommand(command)
        finish()
        status(result.message)
        tone(result.ok ? "Pop" : "Basso")
    }
}
