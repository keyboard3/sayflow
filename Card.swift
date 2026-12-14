import AppKit
import ApplicationServices

enum CardRules {
    static let submit = ["send","submit","next","send update","发送","提交","下一步","下一题","发送更新"]
    static let skip = ["skip","跳过"]
    static let question = ["question","问题","提问","or write your own response","或自行填写回复","或输入自己的回复"]
    static func eligible(_ labels:[String], context:String, hasQuestion:Bool,
                         submits:Int, skips:Int, mixed:Bool) -> Bool {
        guard hasQuestion, submits == 1, skips == 1, !mixed, (2...12).contains(labels.count),
              !labels.contains(""), Set(labels).count == labels.count else { return false }
        return !restricted(labels, context:context)
    }
    static func restricted(_ labels:[String],context:String) -> Bool {
        let all = (context + " " + labels.joined(separator:" ")).lowercased()
        let excluded = ["approval","approve","allow","permission","authorize","run command",
                        "delete","publish","payment","purchase","grant access","push to",
                        "批准","审批","同意","允许","授权","权限","执行命令","删除","发布","支付","付款","推送","重置","安装"]
        return excluded.contains(where:all.contains)
    }
    static func index(_ command:String, count:Int) -> Int? {
        guard ["card_1","card_2","card_3"].contains(command),
              let n = Int(command.suffix(1)), n <= count else { return nil }
        return n-1
    }
}

private typealias AX = AXUIElement
private func label(_ node:AX) -> String {
    for key in ["AXTitle","AXDescription","AXPlaceholderValue","AXValue"] {
        let value = str(node,key).trimmingCharacters(in:.whitespacesAndNewlines)
        if !value.isEmpty { return value.lowercased() }
    }
    return ""
}

// Check the accessible control bounds, not the identity of a nested hit-test child.
private func bounds(_ node:AX) -> CGRect? {
    guard let p = attr(node,"AXPosition"), let s = attr(node,"AXSize"),
          CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero, size = CGSize.zero
    guard AXValueGetValue(p as! AXValue,.cgPoint,&point), AXValueGetValue(s as! AXValue,.cgSize,&size),
          size.width > 0, size.height > 0 else { return nil }
    return CGRect(origin:point,size:size)
}

private func visible(_ node:AX, in window:AX) -> Bool {
    guard let area = bounds(window), let rect = bounds(node),
          area.contains(CGPoint(x:rect.midX,y:rect.midY)),
          attr(node,"AXHidden") as? Bool != true else { return false }
    var actions:CFArray?
    return AXUIElementCopyActionNames(node,&actions) == .success &&
        (actions as? [String] ?? []).contains("AXPress")
}

private struct Question {
    var radios:[AX] = [], send:[AX] = [], skip:[AX] = []
    var text:[String] = []
    var marker = false, mixed = false
    var size = 1
    mutating func merge(_ other:Question) {
        radios += other.radios
        send += other.send
        skip += other.skip
        text += other.text
        marker = marker || other.marker
        mixed = mixed || other.mixed
        size += other.size
    }
    var labels:[String] { radios.map(label) }
    var eligible:Bool {
        size <= 160 && CardRules.eligible(labels, context:text.joined(separator:" "),
            hasQuestion:marker, submits:send.count, skips:skip.count, mixed:mixed)
    }
    func target(_ command:String) -> AX? {
        if command == "card_skip" { return skip.first }
        if command == "card_confirm" {
            let checked = radios.filter { (attr($0,"AXValue") as? NSNumber)?.boolValue == true }
            return checked.count == 1 ? send.first : nil
        }
        guard let i = CardRules.index(command,count:radios.count) else { return nil }
        return radios[i]
    }
}

// Only inspect a bounded subtree on a spoken command. No coordinates or global key fallback.
private final class CardReader {
    var count = 0
    var best = Question()
    var expired = false
    var found:Question?
    let deadline = ProcessInfo.processInfo.systemUptime + 2
    func scan(_ node:AX, depth:Int = 0) -> Question {
        var q = Question()
        guard depth < 50, count < 3200, ProcessInfo.processInfo.systemUptime < deadline else {
            expired = true
            return q
        }
        count += 1
        let role = str(node,"AXRole")
        switch role {
        case "AXRadioButton": q.radios = [node]
        case "AXCheckBox","AXSheet","AXDialog","AXAlert": q.mixed = true
        case "AXButton","AXStaticText","AXTextField","AXTextArea","AXHeading":
            let name = label(node)
            if ["AXTextField","AXTextArea"].contains(role), !Target.isBlank(str(node,"AXValue")) {
                q.mixed = true
            }
            if role == "AXButton" {
                if CardRules.submit.contains(name) { q.send = [node] }
                if CardRules.skip.contains(name) { q.skip = [node] }
            }
            q.marker = CardRules.question.contains(name)
            q.text = [String(name.prefix(1024))]
        case "AXToolbar","AXMenuBar","AXMenu","AXScrollBar": break
        default:
            let children = attr(node,"AXChildren") as? [AX] ?? []
            for part in children.reversed() {
                let item = scan(part,depth:depth+1)
                if expired || found != nil { return q }
                var ordered = item
                ordered.merge(q)
                q = ordered
                if q.size > 160 { q.text.removeAll() }
            }
        }
        if !q.radios.isEmpty && q.size <= 160 && q.send.count + q.skip.count >= best.send.count + best.skip.count {
            best = q
            if q.eligible { found = q }
        }
        return q
    }
}

struct CardResult {
    let message:String
    let ok:Bool
    init(_ text:String,_ success:Bool = false) { message = text; ok = success }
}

func runCardCommand(_ command:String) -> CardResult {
    guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == "com.openai.codex"
        else { return CardResult("卡片仅适用于前台 Codex") }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root,0.25)
    AXUIElementSetAttributeValue(root,"AXManualAccessibility" as CFString,kCFBooleanTrue)
    guard let win = child(root,"AXFocusedWindow"), child(win,"AXSheet") == nil,
          str(win,"AXSubrole") == "AXStandardWindow" else { return CardResult("未找到普通窗口") }
    let reader = CardReader()
    _ = reader.scan(win)
    guard let q = reader.found else {
        let b = reader.best
        if b.marker && !b.radios.isEmpty && CardRules.restricted(b.labels,context:b.text.joined(separator:" ")) {
            return CardResult("已听到口令 · 涉及敏感词，请手动选择")
        }
        return CardResult("未定位普通问题 · 单选\(b.radios.count) 提交\(b.send.count) 跳过\(b.skip.count) 标识\(b.marker) 超时\(reader.expired)")
    }
    if command == "card_probe" {
        let n = q.radios.filter { visible($0,in:win) && attr($0,"AXEnabled") as? Bool == true }.count
        return CardResult("可操作单选 \(n)/\(q.radios.count) · 提交和跳过各 1", n == q.radios.count)
    }
    guard let button = q.target(command), attr(button,"AXEnabled") as? Bool == true else {
        return CardResult("无对应选项或按钮不可用")
    }
    let again = CardReader()
    _ = again.scan(win)
    guard let fresh = again.found else { return CardResult("复核时未找到问题") }
    guard fresh.labels == q.labels, fresh.text == q.text else { return CardResult("问题内容已变") }
    guard let target = fresh.target(command), CFEqual(target,button),
          attr(target,"AXEnabled") as? Bool == true else { return CardResult("选项已变化或禁用") }
    guard visible(target,in:win) else { return CardResult("控件不在窗口内或不支持按下") }
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
          let current = child(root,"AXFocusedWindow"), CFEqual(win,current) else {
        return CardResult("前台窗口已变，未执行")
    }
    guard AXUIElementPerformAction(target,kAXPressAction as CFString) == .success else {
        return CardResult("无法确认卡片操作，请查看原问题")
    }
    return CardResult("已按卡片控件 · " + command,true)
}

enum BridgeRules {
    static func valid(_ text:String) -> Bool {
        let uuid = #"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"#
        let pattern = #"\A接续原 Codex 会话 · 仅本次授权\s+请求号 \#(uuid)\s+接续 Codex 会话 .+?\s+目录 /.+?\s+会话 \#(uuid)\s+基于轮次 \#(uuid)\s+仅向这个会话发送以下正文一次。请核对涉及的外部操作。\s+\S.*?\s+—— 任务内容结束 ——\z"#
        return text.components(separatedBy:"接续原 Codex 会话 · 仅本次授权").count == 2 &&
            text.range(of:"(?s)" + pattern,options:.regularExpression) != nil
    }
}

private struct BridgeCard {
    let text:String
    let run:AX
    let deny:AX
    let page:AX
}

private final class BridgeReader {
    private let deadline = ProcessInfo.processInfo.systemUptime + 2
    private var remaining = 3500
    private var regions = [AX]()
    private var incomplete = false
    private func walk(_ node:AX, depth:Int = 0, visit:(AX,String)->Bool) {
        guard !incomplete, depth < 55, remaining > 0,
              ProcessInfo.processInfo.systemUptime < deadline else { incomplete = true; return }
        remaining -= 1
        let role = str(node,"AXRole")
        guard visit(node,role), !["AXButton","AXStaticText","AXTextField","AXTextArea",
              "AXMenuBar","AXToolbar","AXTabGroup","AXScrollBar"].contains(role) else { return }
        for part in attr(node,"AXChildren") as? [AX] ?? [] {
            walk(part,depth:depth+1,visit:visit)
        }
    }
    func read(_ window:AX) -> BridgeCard? {
        walk(window) { n,role in
            if role == "AXWebArea" { return webURL(n).hasPrefix("http://127.0.0.1:9120/") }
            if role == "AXGroup" && ["approval needed","需要审批"].contains(label(n)) {
                self.regions.append(n)
                return false
            }
            return true
        }
        guard regions.count == 1, let region = regions.first,
              webURL(region).hasPrefix("http://127.0.0.1:9120/") else { return nil }
        var articles = [AX]()
        walk(region) { n,_ in
            if str(n,"AXSubrole") == "AXDocumentArticle" { articles.append(n); return false }
            return true
        }
        guard articles.count == 1, let article = articles.first else { return nil }
        var texts = [String](), buttons = [AX]()
        walk(article) { n,role in
            if role == "AXStaticText" { texts.append(str(n,"AXValue")) }
            if role == "AXButton" { buttons.append(n) }
            return true
        }
        guard !incomplete, buttons.count == 2,
              ["reject","拒绝"].contains(label(buttons[0])),
              ["run","run ↵","运行","运行 ↵"].contains(label(buttons[1])),
              let start = texts.firstIndex(where:{$0.hasPrefix("接续原 Codex 会话")}),
              start > 0, ["Command","命令"].contains(texts[start-1]) else { return nil }
        let text = texts[start...].joined(separator:"")
        guard BridgeRules.valid(text) else { return nil }
        return BridgeCard(text:text,run:buttons[1],deny:buttons[0],page:region)
    }
}

func runBridgeCommand(_ command:String) -> CardResult {
    guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == "com.google.Chrome",
          weTypeActive() != true else { return CardResult("请在 Chrome 前台打开 Hermes 并结束听写") }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root,0.25)
    guard let win = child(root,"AXFocusedWindow"), str(win,"AXSubrole") == "AXStandardWindow",
          child(win,"AXSheet") == nil, let card = BridgeReader().read(win) else {
        return CardResult("未找到唯一可核实的 Hermes 接续审批")
    }
    func actionable(_ button:AX) -> Bool {
        guard visible(button,in:win), attr(button,"AXEnabled") as? Bool == true,
              let rect = bounds(button) else { return false }
        var hit:AX?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(rect.midX),Float(rect.midY),&hit) == .success else {return false}
        for _ in 0..<6 {
            guard let node = hit else {break}
            if CFEqual(node,button) {return true}
            hit = child(node,"AXParent")
        }
        return false
    }
    guard actionable(card.run), actionable(card.deny) else {return CardResult("审批按钮被遮挡或不可用")}
    if command == "bridge_probe" {return CardResult("已找到 Codex 单次接续审批",true)}
    guard ["bridge_allow","bridge_deny"].contains(command),
          let fresh = BridgeReader().read(win), fresh.text == card.text,
          CFEqual(fresh.page,card.page), CFEqual(fresh.run,card.run), CFEqual(fresh.deny,card.deny),
          NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
          let current = child(root,"AXFocusedWindow"), CFEqual(win,current)
          else {return CardResult("审批或窗口已变，未执行")}
    let allow = command == "bridge_allow"
    let button = allow ? fresh.run : fresh.deny
    guard actionable(button), AXUIElementPerformAction(button,kAXPressAction as CFString) == .success
          else {return CardResult("未确认审批操作，请核对卡片")}
    return CardResult(allow ? "已按仅本次批准" : "已按拒绝",true)
}
