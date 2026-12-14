import Foundation
let cases: [(String,String?)] = [
 ("你好，确认发送。","你好"), ("请只回复成功。确认发送","请只回复成功。"),
 ("确认发送",nil), ("先别确认发送给他",nil), ("/approve 确认发送",nil),
 ("第一行\n第二行确认发送",nil), ("取消输入",nil),("请解释确认发送，确认发送",nil)]
for (input,expected) in cases { precondition(bodyText(input) == expected) }
print("Passed",cases.count,"draft checks")
for blank in ["","\n","\u{200b}","\u{FEFF}"," "] { precondition(Target.isBlank(blank)) }
precondition(!Target.isBlank("\n有草稿\u{200b}"))
print("Passed 6 empty field checks")
precondition(Target.completionChanged("\n","下一步"))
precondition(Target.completionChanged("一","一二"))
precondition(!Target.completionChanged("一","一\n"))
precondition(!Target.completionChanged("", "\u{200B}"))
precondition(!Target.completionChanged(nil, "正文"))
precondition(!Target.completionChanged("正文", nil))
print("Passed 6 Tab change checks")
precondition(Target.canSubmit(.codex,draft:"问题"))
precondition(Target.canSubmit(.hermes,draft:"你好"))
precondition(Target.canSubmit(.other,draft:"你好"))
precondition(!Target.canSubmit(.codex,draft:"\u{200b}\n"))
precondition(!Target.canSubmit(.hermes,draft:" /approve"))
precondition(!Target.canSubmit(.codex,draft:nil))
precondition(Target.canSubmit(.codex,draft:"建议",completionOf:"\n"))
precondition(Target.canSubmit(.codex,draft:"继续开发",completionOf:"继续"))
precondition(!Target.canSubmit(.codex,draft:"旧草稿",completionOf:"旧草稿"))
precondition(!Target.canSubmit(.codex,draft:"替换",completionOf:"草稿"))
precondition(!Target.canSubmit(.hermes,draft:"建议",completionOf:""))
precondition(!Target.canSubmit(.codex,draft:"/approve",completionOf:""))
print("Passed 12 send checks")
let chat = "http://127.0.0.1:9120/#/local-test"
precondition(Target.sameHermesChat(chat,chat))
precondition(!Target.sameHermesChat(chat,chat+"2"))
precondition(!Target.sameHermesChat("",""))
precondition(!Target.sameHermesChat("https://other/", "https://other/"))
print("Passed 4 Hermes route checks")
func allowed(_ names:[String], _ text:String = "Color",_ marker:Bool = true,
             _ send:Int = 1,_ skip:Int = 1,_ mixed:Bool = false) -> Bool {
    CardRules.eligible(names,context:text,hasQuestion:marker,submits:send,skips:skip,mixed:mixed)
}
let options = ["红色","蓝色","绿色"]
precondition(allowed(options))
precondition(!allowed(options,"授权执行命令"))
precondition(!allowed(["Allow once","Cancel"]))
precondition(!allowed(["红色","红色"]))
precondition(!allowed(options,"Color",false))
precondition(!allowed(options,"Color",true,2))
precondition(!allowed(options,"Color",true,1,0))
precondition(!allowed(options,"Color",true,1,1,true))
precondition(CardRules.index("card_2",count:3) == 1)
precondition(CardRules.index("card_3",count:2) == nil)
precondition(CardRules.index("card_confirm",count:3) == nil)
print("Passed 11 question checks")
let larkURL = "file:///Applications/Lark.app/Contents/Frameworks/version/Resources/webcontent/messenger/messenger-chat/zh-CN.html"
precondition(Feishu.isChat("com.electron.lark",larkURL,"AXTextArea"))
precondition(!Feishu.isChat("com.electron.lark",larkURL,"AXTextField"))
precondition(!Feishu.isChat("com.electron.lark",larkURL.replacingOccurrences(of:"messenger-chat",with:"search-command-bar"),"AXTextArea"))
precondition(!Feishu.isChat("com.google.Chrome",larkURL,"AXTextArea"))
precondition(Feishu.placeholder(Feishu.clean("发送给 测试\n\u{200b}\n\u{200b}"),recipient:"测试"))
precondition(!Feishu.placeholder("发送给 其他人",recipient:"测试"))
precondition(Feishu.placeholder("可以向自己发送文件或转发消息",recipient:"测试"))
precondition(Feishu.clean("语流测试\u{200b}\n\u{200b}") == "语流测试")
precondition(Target.canSubmit(.feishu,draft:"语流测试"))
precondition(!Target.canSubmit(.feishu,draft:"/approve"))
precondition(!Target.canSubmit(.feishu,draft:"正文",completionOf:""))
print("Passed 11 Feishu checks")
precondition(CardRules.restricted(["允许","拒绝"],context:""))
for id in ["com.apple.Terminal","com.googlecode.iterm2","com.mitchellh.ghostty","dev.warp.Warp-Stable"] {
    precondition(!KeyboardPolicy.allows(id,role:"AXTextArea",subrole:"",hint:""))
}
precondition(KeyboardPolicy.allows("org.editor",role:"AXTextArea",subrole:"",hint:""))
precondition(!KeyboardPolicy.allows("org.editor",role:"AXTextField",subrole:"AXSecureTextField",hint:""))
precondition(!KeyboardPolicy.allows("org.editor",role:"AXTextArea",subrole:"",hint:"xterm-helper-textarea"))
precondition(KeyboardPolicy.normalized("可以向自己发送文件或转发消息\n\u{200b}",surface:.feishu).isEmpty)
precondition(KeyboardPolicy.normalized("语流测试\u{200b}\n\u{200b}",surface:.feishu) == "语流测试")
let plan = KeyboardPolicy.submission("语流测试，确认发送。",before:"")
precondition(plan?.body == "语流测试" && plan?.suffix == "，确认发送。")
precondition(KeyboardPolicy.submission("已有文字加一句。确认发送",before:"已有文字")?.body == "已有文字加一句。")
for invalid in ["确认发送","不要确认发送给他","/approve确认发送","无口令","重复确认发送确认发送","两行\n正文确认发送"] {
    precondition(KeyboardPolicy.submission(invalid,before:"") == nil)
}
precondition(KeyboardPolicy.submission("旧草稿确认发送",before:"旧草稿") == nil)
precondition(KeyboardPolicy.submission("新草稿确认发送",before:"旧草稿") == nil)
print("Passed inline keyboard checks")
let richText = "🌊测试确认发送\u{200B}\n\u{200B}"
precondition(KeyboardPolicy.isSuffixRange(NSRange(location:4,length:4),raw:richText,suffix:"确认发送"))
precondition(!KeyboardPolicy.isSuffixRange(NSRange(location:4,length:4),raw:"🌊测试确认发送文字",suffix:"确认发送"))
precondition(!KeyboardPolicy.isSuffixRange(NSRange(location:2,length:4),raw:richText,suffix:"确认发送"))
precondition(!KeyboardPolicy.isSuffixRange(NSRange(location:4,length:40),raw:richText,suffix:"确认发送"))
print("Passed 4 UTF-16 selection checks")
let sendExamples = ["贾维斯发送","贾维斯，发送。","嘿，贾维斯发送","Jarvis 发送","确认发送","贾威斯发送","贾维斯按回车"]
for command in sendExamples {
    let raw = "七加八等于几，" + command
    let cleaned = KeyboardPolicy.submission(raw,before:"")
    precondition(cleaned?.body == "七加八等于几")
    precondition(cleaned?.suffix == "，" + command)
    precondition(KeyboardPolicy.submission(command,before:"") == nil)
}
precondition(KeyboardPolicy.submission("我刚说“确认发送”没反应。贾维斯发送",before:"")?.body == "我刚说“确认发送”没反应。")
precondition(KeyboardPolicy.submission("为什么确认发送没生效？确认发送",before:"")?.body == "为什么确认发送没生效？")
for invalid in ["正文贾维斯发送给同事","正文贾维斯不要发送","正文贾维斯发送贾维斯发送","/approve贾维斯发送","旧草稿，贾维斯发送"] {
    precondition(KeyboardPolicy.submission(invalid,before:invalid.hasPrefix("旧") ? "旧草稿" : "") == nil)
}
print("Passed unified send suffix checks")
var watch = DictationWatch()
let sample = "九加六等于几？贾维斯发送。"
precondition(watch.sample(sample,before:"",active:true,now:0) == .wait)
precondition(watch.sample(sample,before:"",active:true,now:1.19) == .wait)
precondition(watch.sample(sample,before:"",active:true,now:1.2) == .send)
for invalid in ["贾维斯发送","九加六等于几确认发送","九加六等于几贾维斯发送给他","九加六等于几贾维斯别发送"] {
    precondition(watch.sample(invalid,before:"",active:true,now:2) == .wait)
    precondition(watch.sample(invalid,before:"",active:true,now:4) == .wait)
}
precondition(watch.sample(sample,before:sample,active:true,now:5) == .wait)
precondition(watch.sample(sample,before:"",active:true,now:6) == .wait)
precondition(watch.sample("新"+sample,before:"",active:true,now:7.3) == .wait)
precondition(watch.sample("新"+sample,before:"",active:nil,now:9) == .wait)
for i in 0..<6 { precondition(watch.sample(nil,before:"",active:false,now:10+Double(i)) == .wait) }
precondition(watch.sample(nil,before:"",active:false,now:16) == .stopped)
print("Passed stable WeType command and audio dropout checks")

let request = "00000000-0000-4000-8000-000000000001"
let approvalText = """
接续原 Codex 会话 · 仅本次授权
请求号 \(request)

接续 Codex 会话 测试
目录 /example
会话 \(request)
基于轮次 \(request)
仅向这个会话发送以下正文一次。请核对涉及的外部操作。

算术题

—— 任务内容结束 ——
"""
precondition(BridgeRules.valid(approvalText))
for changed in ["", "echo "+approvalText, approvalText+approvalText, approvalText+" extra",
                approvalText.replacingOccurrences(of:"仅本次授权",with:"永久授权"),
                approvalText.replacingOccurrences(of:"请求号 "+request,with:"请求号 invalid")] {
    precondition(!BridgeRules.valid(changed))
}
print("Passed bridge approval format checks")
