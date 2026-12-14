import AppKit
import ApplicationServices
import CoreAudio

func attr(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
    return result
}
func child(_ element: AXUIElement, _ key: String) -> AXUIElement? {
    guard let item = attr(element,key), CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
    return (item as! AXUIElement)
}
func str(_ e: AXUIElement, _ key: String) -> String { attr(e,key) as? String ?? "" }

func press(_ code: CGKeyCode, flags: CGEventFlags = []) {
    guard let down = CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:true),
          let up = CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:false) else { return }
    down.flags = flags
    if code == 58 {
        down.type = .flagsChanged
        down.flags = [.maskAlternate, CGEventFlags(rawValue:0x20)]
        up.type = .flagsChanged
    }
    up.flags = []
    down.post(tap:.cghidEventTap)
    usleep(code == 58 ? 75000 : 12000)
    up.post(tap:.cghidEventTap)
}

func weTypeActive() -> Bool? {
    guard var pid = NSRunningApplication.runningApplications(withBundleIdentifier:"com.tencent.inputmethod.wetype").first?.processIdentifier else { return nil }
    var addr = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyTranslatePIDToProcessObject,mScope:kAudioObjectPropertyScopeGlobal,mElement:0)
    var process: AudioObjectID = 0
    var size: UInt32 = 4
    guard AudioObjectGetPropertyData(1,&addr,4,&pid,&size,&process) == 0, process != 0 else { return nil }
    addr.mSelector = kAudioProcessPropertyIsRunningInput
    var state: UInt32 = 0
    guard AudioObjectGetPropertyData(process,&addr,0,nil,&size,&state) == 0 else { return nil }
    return state != 0
}

func webURL(_ field: AXUIElement) -> String {
    var node = field
    for _ in 0..<40 {
        if str(node,"AXRole") == "AXWebArea" {
            let url = attr(node,"AXURL")
            return (url as? URL)?.absoluteString ?? (url as? String ?? "")
        }
        guard let parent = child(node,"AXParent") else { break }
        node = parent
    }
    return ""
}

enum Feishu {
    static func isChat(_ id:String, _ url:String, _ role:String) -> Bool {
        id == "com.electron.lark" && role == "AXTextArea" &&
        url.hasPrefix("file:///Applications/Lark.app/Contents/Frameworks/") &&
        url.hasSuffix("/webcontent/messenger/messenger-chat/zh-CN.html")
    }
    static func clean(_ text:String) -> String {
        text.trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{200B}\u{FEFF}")))
    }
    static func placeholder(_ text:String, recipient:String) -> Bool {
        !recipient.isEmpty && (text == "可以向自己发送文件或转发消息" || text == "发送给 " + recipient)
    }
}

// Compare only. Never send this normalized representation.
struct DictationCheck {
    let spoken: SpokenSend?
    private var key: Int
    private let live: Bool
    private(set) var retries = 0

    static func formatting(_ text:String) -> String {
        let folded = text.replacingOccurrences(of:"，",with:",")
            .replacingOccurrences(of:"？",with:"?")
            .replacingOccurrences(of:"！",with:"!")
        // Keep whitespace between ASCII tokens and preserve numeric punctuation.
        return folded.replacingOccurrences(
            of:#"(?<=[\p{Han}。！？!?])[ \u00a0\u3000]+|[ \u00a0\u3000]+(?=[\p{Han}。！？!?])"#,
            with:"", options:.regularExpression)
    }
    init(_ body:String, spoken:SpokenSend?, live:Bool = false) {
        self.live = live
        self.spoken = spoken
        key = Self.formatting(body).hashValue
    }
    func agrees(_ body:String) -> Bool {
        Self.formatting(body).hashValue == key
    }
    mutating func acceptStableBody(_ body:String) -> Bool {
        guard live else { return agrees(body) }
        key = Self.formatting(body).hashValue
        return true
    }
    mutating func retry() -> Bool {
        guard retries < 2 else { return false }
        retries += 1
        return true
    }
}

enum KeyboardPolicy {
    static func allows(_ bundle:String, role:String, subrole:String, hint:String) -> Bool {
        let id = bundle.lowercased()
        let blocked = ["terminal","iterm","warp","ghostty","alacritty","wezterm","kitty","hyper","tabby","password","keychain"]
        let markers = ["terminal","xterm","终端","password","密码","passcode","securetext","命令行"]
        let traits = (subrole + " " + hint).lowercased()
        return !id.isEmpty && !blocked.contains(where:id.contains)
            && ["AXTextArea","AXTextField"].contains(role)
            && !markers.contains(where:traits.contains)
    }
    static func normalized(_ raw:String, surface:Surface) -> String {
        let text = Feishu.clean(raw)
        if surface == .feishu && (text == "可以向自己发送文件或转发消息" || text.hasPrefix("发送给 ")) && raw.contains("\u{200B}") && raw.contains("\n") {
            return ""
        }
        return text
    }
    static func isSuffixRange(_ span:NSRange, raw:String, suffix:String) -> Bool {
        guard span.length > 0, let r = Range(span,in:raw) else { return false }
        return raw[r] == suffix && Target.isBlank(String(raw[r.upperBound...]))
    }
    static func partialSuffix(_ span:NSRange, raw:String, suffix:String) -> Bool {
        guard span.length > 0, let range = Range(span,in:raw),
              let full = raw.range(of:suffix,options:.backwards),
              range.lowerBound > full.lowerBound, range.upperBound == full.upperBound,
              Target.isBlank(String(raw[full.upperBound...])) else { return false }
        return true
    }
    static func submission(_ raw:String, before:String, spoken: SpokenSend? = nil) -> (body:String,suffix:String)? {
        guard let text = bodyText(raw, spoken:spoken), raw.hasPrefix(text), text.hasPrefix(before),
              text.count > before.count, !text.hasPrefix("／") else { return nil }
        let suffix = String(raw.dropFirst(text.count))
        guard suffix.count <= 18, !suffix.contains("\n"), !suffix.contains("\r") else { return nil }
        return (text,suffix)
    }
}

enum Surface: String { case feishu = "飞书", codex = "Codex", hermes = "Hermes", other = "普通输入框" }
struct Target {
    let app: NSRunningApplication
    let win, field: AXUIElement
    let title, url: String
    let surface: Surface
    static func capture() -> Target? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.4)
        let id = app.bundleIdentifier ?? ""
        if ["com.openai.codex","com.google.Chrome","com.electron.lark"].contains(id) {
            AXUIElementSetAttributeValue(root,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        }
        guard let win = child(root,"AXFocusedWindow"), let field = child(root,"AXFocusedUIElement") else { return nil }
        guard ["AXTextArea","AXTextField"].contains(str(field,"AXRole")),
              !str(field,"AXSubrole").contains("Secure"), attr(field,"AXEnabled") as? Bool != false else { return nil }
        let title = str(win,"AXTitle")
        let url = webURL(field)
        let hint = ["AXDescription","AXTitle","AXPlaceholderValue","AXHelp","AXDOMIdentifier"].map { str(field,$0) }.joined(separator:" ").lowercased()
        let richComposer = (attr(field, "AXDOMClassList") as? [String] ?? []).contains("ProseMirror")
        let classes = (attr(field,"AXDOMClassList") as? [String] ?? []).joined(separator:" ")
        guard KeyboardPolicy.allows(id,role:str(field,"AXRole"),subrole:str(field,"AXSubrole"),hint:hint+" "+classes),
              attr(field,"AXEditable") as? Bool != false else { return nil }
        var surface = Surface.other
        if id == "com.google.Chrome", url.hasPrefix("http://127.0.0.1:9120/"), hint.contains("message hermes") || hint.contains("发送给 hermes") {
            surface = .hermes
        }
        if id == "com.openai.codex", str(field,"AXRole") == "AXTextArea",
           richComposer || ["codex","follow-up","follow up","ask anything","message chatgpt","后续","追问","输入消息","发送消息","询问任何"].contains(where:hint.contains) {
            surface = .codex
        }
        if Feishu.isChat(id,url,str(field,"AXRole")) { surface = .feishu }
        return Target(app:app,win:win,field:field,title:title,url:url,surface:surface)
    }
    var value: String? {
        guard let raw = attr(field,"AXValue") as? String else { return nil }
        return KeyboardPolicy.normalized(raw,surface:surface)
    }
    var selection:String? { attr(field,"AXSelectedText") as? String }
    var selectedRange:NSRange? {
        guard let value = attr(field,"AXSelectedTextRange"),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue,.cfRange,&range), range.location >= 0,
              range.length >= 0 else { return nil }
        return NSRange(location:range.location,length:range.length)
    }
    func suffixSelected(_ suffix:String) -> Bool {
        if selection == suffix { return true }
        guard let span = selectedRange, let raw = attr(field,"AXValue") as? String else { return false }
        return KeyboardPolicy.isSuffixRange(span,raw:raw,suffix:suffix)
    }
    func partiallySelected(_ suffix:String) -> Bool {
        guard let span = selectedRange, let raw = attr(field,"AXValue") as? String else {
            guard let part = selection else { return false }
            return !part.isEmpty && part != suffix && suffix.hasSuffix(part)
        }
        return KeyboardPolicy.partialSuffix(span,raw:raw,suffix:suffix)
    }
    func markSuffix(_ suffix:String) -> Bool {
        guard let raw = attr(field,"AXValue") as? String,
              let range = raw.range(of:suffix, options:.backwards), Target.isBlank(String(raw[range.upperBound...])),
              matches() else { return false }
        let ns = NSRange(range,in:raw)
        var span = CFRange(location:ns.location,length:ns.length)
        guard let ref = AXValueCreate(.cfRange,&span) else { return false }
        return AXUIElementSetAttributeValue(field,"AXSelectedTextRange" as CFString,ref) == .success
    }
    static func isBlank(_ v:String) -> Bool {
        v.trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{200B}\u{FEFF}"))).isEmpty
    }
    static func completionChanged(_ before:String?, _ after:String?) -> Bool {
        guard let before, let after, !isBlank(after) else { return false }
        return before.trimmingCharacters(in:.whitespacesAndNewlines) != after.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    static func canSubmit(_ surface:Surface, draft:String?, completionOf before:String? = nil) -> Bool {
        guard let draft, !isBlank(draft) else { return false }
        let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{200B}\u{FEFF}"))
        let body = draft.trimmingCharacters(in:edges)
        guard !body.hasPrefix("/"), !body.hasPrefix("／") else { return false }
        guard let before else { return true }
        let prefix = before.trimmingCharacters(in:edges)
        return surface == .codex && body.count > prefix.count && body.hasPrefix(prefix)
    }
    var blank:Bool {
        if let v = value { return Self.isBlank(v) }
        if surface == .feishu { return false }
        return (attr(field,"AXNumberOfCharacters") as? NSNumber)?.intValue == 0
    }
    static func sameHermesChat(_ original:String, _ observed:String) -> Bool {
        original.hasPrefix("http://127.0.0.1:9120/#/local-") &&
        original.count > "http://127.0.0.1:9120/#/local-".count && original == observed
    }
    // Read-only feedback. Never use this weaker condition to authorize a keypress.
    func clearedAfterSend() -> Bool {
        guard surface == .hermes else { return matches() && blank }
        if blank && webURL(field) == url { return true }
        guard let now = Target.capture(), now.surface == .hermes,
              app.processIdentifier == now.app.processIdentifier, CFEqual(win, now.win),
              Self.sameHermesChat(url, now.url) else { return false }
        return now.blank
    }
    func sameWindowAndRoute(_ now:Target) -> Bool {
        app.processIdentifier == now.app.processIdentifier && CFEqual(win,now.win) &&
            title == now.title && url == now.url && surface == now.surface
    }
    func matches() -> Bool {
        guard let now = Target.capture() else { return false }
        return sameWindowAndRoute(now) && CFEqual(field,now.field)
    }
}

// Match the last spoken command only. Earlier mentions belong to the message.
func trailingCommand(_ raw:String) -> Range<String.Index>? {
    let pattern = #"(?i)(?:确\s*认\s*发\s*送|(?:(?:嘿|嗨|hey)[\s,，、]*)?(?:[贾甲佳加][维威][斯丝思]|jarvis)[\s,，、]*(?:发\s*送|(?:按)?回车))[\s。，！、,.!?？]*$"#
    return raw.range(of:pattern,options:.regularExpression)
}

// Text alone must never trigger a phonetic match.
enum SpokenSend {
    case jarvis, confirm

    func suffixStart(_ text:String) -> String.Index? {
        let sounds = self == .jarvis ? ["jia","wei","si","fa","song"] : ["que","ren","fa","song"]
        var index = text.endIndex
        var differences = 0
        for (offset, expected) in sounds.reversed().enumerated() {
            let skip = offset == 0 ? " ，,、。！.!?？" : " ，,、"
            while index > text.startIndex && skip.contains(text[text.index(before:index)]) {
                index = text.index(before:index)
            }
            guard index > text.startIndex else { return nil }
            index = text.index(before:index)
            let char = text[index]
            guard ("一"..."龥").contains(String(char)),
                  let latin = String(char).applyingTransform(.mandarinToLatin, reverse:false) else { return nil }
            let sound = latin.folding(options:.diacriticInsensitive, locale:nil)
            if sound != expected {
                guard differences == 0, ["jia":"jiao","si":"shi","song":"su"][expected] == sound else { return nil }
                differences += 1
            }
        }
        if self == .jarvis, let greeting = text[..<index].range(of:#"(?i)(?:嘿|嗨|hey)[ ，,、]*$"#,options:.regularExpression) {
            return greeting.lowerBound
        }
        return index
    }
}

func bodyText(_ raw: String, spoken: SpokenSend? = nil) -> String? {
    let clean = raw.trimmingCharacters(in:.whitespacesAndNewlines)
    guard let start = trailingCommand(clean)?.lowerBound ?? spoken?.suffixStart(clean) else { return nil }
    let text = String(clean[..<start]).trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"，,、")))
    guard spoken == nil || (SpokenSend.jarvis.suffixStart(text) == nil && SpokenSend.confirm.suffixStart(text) == nil) else { return nil }
    guard !text.isEmpty, !text.hasPrefix("/"), !text.hasPrefix("／"), trailingCommand(text) == nil,
          !text.contains("\n"), !text.contains("\r"), !text.contains("\t") else { return nil }
    return text
}

// A second signal for an active SayFlow session only. Never scan idle drafts.
struct DictationWatch {
    private var candidate:String?
    private var since:TimeInterval = 0
    private var inactive = 0
    enum Decision { case wait, send, stopped }
    mutating func sample(_ raw:String?, before:String, active:Bool?, now:TimeInterval) -> Decision {
        inactive = active == false ? inactive + 1 : 0
        guard let raw, raw.range(of:#"贾维斯[ ，,、]*发送[。，！、,.!?？ ]*$"#,options:.regularExpression) != nil,
              let plan = KeyboardPolicy.submission(raw,before:before),
              plan.suffix.contains("贾维斯") else {
            candidate = nil
            return inactive >= 7 ? .stopped : .wait
        }
        if candidate != raw { candidate = raw; since = now }
        if now - since >= 1.2 && active != nil { return .send }
        return inactive >= 7 ? .stopped : .wait
    }
}
