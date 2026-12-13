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
