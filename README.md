# SayFlow · 语流

用中文语音控制 macOS 当前输入框。说「嘿，贾维斯」开始微信输入法听写，停顿后说「贾维斯发送」或「确认发送」。也可以对已有草稿说「贾维斯发送」，或在 Codex 里用语音采纳补全、选择普通问答选项。

**实验性源码版** · Apple Silicon · macOS 14.2+ · Swift + Python 3.14

SayFlow 本地识别固定口令。正文听写交给微信输入法，音频处理和联网行为取决于输入法及其设置。使用快捷键无需配置大模型 API。项目由社区独立开发。

## 先试一条

在给自己的测试聊天里点空白输入框。说「嘿，贾维斯」，等提示音和微信输入法话筒出现，说「七加八等于几」。保持微信收音，停一秒，单独说一次「贾维斯发送」。SayFlow 尝试选中并删除口令，核对剩余正文，再按一次发送键。

双音表示检测到输入框已清空，不能证明送达。低音表示未执行或结果不确定，先核对原窗口，避免重复发送。可随时在菜单栏 **SF** 暂停监听或退出。

## 安装

需要 Xcode Command Line Tools、[uv](https://docs.astral.sh/uv/)、[微信输入法](https://z.weixin.qq.com/)。在微信输入法中把免提语音输入设为轻按一次左 Option。先手动确认该键能开始和结束听写。

```bash
git clone https://github.com/keyboard3/sayflow.git
cd sayflow
uv sync --frozen
```

先阅读下方模型条款。接受相应条款后再运行下载脚本。它从 sherpa-onnx 的 GitHub Releases 下载约 164 MB，校验 SHA-256 后提取模型，不覆盖已有文件。

```bash
./fetch-models.sh
./build.sh
mkdir -p ~/Applications
test ! -e ~/Applications/SayFlow.app && ditto .build/SayFlow.app ~/Applications/SayFlow.app
open ~/Applications/SayFlow.app
```

若已安装同名应用，上述命令会保留并打开旧版。更新时先退出应用，备份旧版，再替换。应用默认使用本机临时签名，更新可能需要重新授予权限。**保留项目目录和 .venv**，应用启动时会调用构建时的 Python 路径。移动目录后需重新构建。

在系统设置的「隐私与安全性」中为 SayFlow 开启麦克风和辅助功能。前者用于监听口令，后者用于读取当前编辑器、操作选区和模拟按键。菜单栏显示 SF 后即可使用。登录启动默认关闭，可自行开启。

## 可选的个人唤醒模板

默认只使用 Silero VAD 和 SenseVoice。安装好上面的依赖、模型以及 CMake 和 SDL2 后，可以增加 [Jarvis](https://github.com/LokalOptima/jarvis/tree/cf63c1eee92d8731e9eceab1dae683c4e6c24858)。准备一个仓库外的目录，放入约 8 个单声道、16 kHz、16 位 PCM 的 `.wav` 文件，每个文件只说一次「嘿，贾维斯」，覆盖平时使用的距离。

```bash
./prepare-jarvis.sh "$HOME/SayFlowSamples"
SAYFLOW_JARVIS=1 ./build.sh
```

准备脚本下载并校验固定版本源码和两个模型，在本机编译、提取特征。原录音由你保管。个人模板会存放在 `models/jarvis/`、`.build/` 和构建出的应用内，请勿分享这些目录或应用。默认重新构建会移除构建包里的模板，安装时请完整替换旧应用。Jarvis 只负责唤醒，动作由 SenseVoice 识别。模板不能验证说话人身份。

## 可选的 Hermes 接续审批

默认关闭。只有已部署兼容的接续插件时才需要设置 `SAYFLOW_BRIDGE=1 ./build.sh`，可与上面的环境变量合用。本仓库不包含该插件。仅支持 Chrome 前台 `http://127.0.0.1:9120/` 上符合「接续原 Codex 会话 · 仅本次授权」格式的单张卡片。先核对会话和任务，再说「贾维斯检查审批」「贾维斯批准」或「贾维斯拒绝」。检查是可选操作，直接说批准可能立即触发执行。环境中的其他声音也可能触发审批。

## 口令

| 场景 | 说法 | 动作 |
|---|---|---|
| 开始听写 | 嘿，贾维斯 | 在当前输入框触发左 Option |
| 听写中 | 贾维斯发送 / 确认发送 | 结束听写，核对正文后尝试发送 |
| 听写中 | 结束听写、取消输入 | 停止，保留已写入的文字，可能包含口令 |
| 待机 | 贾维斯发送 | 无需先唤醒，聚焦非空草稿后按 Enter，Codex 可在菜单中改用 ⌘Enter |
| 待机 | 贾维斯换行、补全、取消 | 分别按 Shift+Enter、Tab、Esc，每次都带上「贾维斯」 |
| 待机 | 贾维斯撤销、贾维斯全选 | ⌘Z、⌘A |
| Codex | 贾维斯补全发送 | 按 Tab，检查原文保留且文字增长，再尝试发送 |
| Codex 普通问答 | 贾维斯检查卡片 | 只读检查可操作选项 |
| Codex 普通问答 | 贾维斯选一、贾维斯选二、贾维斯选三 | 按一次对应单选项，可能直接提交或进入下一题 |
| Codex 普通问答 | 贾维斯确认选择、贾维斯跳过 | 按本题的提交或跳过按钮 |

## 使用边界

- **按键作用由当前应用决定。** Enter 可能发送消息、提交表单或换行。请先确认收件人和光标位置。程序无法验证收件人身份，也没有声纹鉴权。旁人或扬声器声音可能触发操作。
- 仅适用于暴露兼容 macOS 辅助功能信息的编辑器。已过滤部分终端和密码框，不能覆盖所有自定义控件。处理敏感内容、终端命令或重要审批前请暂停监听。
- 自动确认面向单行纯文本，在空框或草稿末尾听写。**以微信停止收音后稳定的最终正文为准**，输入法最后修正的字词也可能发出。只有语音识别命中发送指令时才允许按近音定位口令。程序只清理末尾口令，遇到文字变化最多重新定位两次，删除后核对剩余正文。正文仍在变化、选区不可读或焦点变化时可能中止。遇到残留口令，请先核对原框和发送记录。
- **听写中可能自动发送。** SayFlow 启动微信听写后，如果本轮新增正文以「贾维斯发送」结尾，文本稳定至少 1.2 秒，即使本地语音识别漏听，也会尝试停止收音、清理口令并发送。口述或粘贴带有该结尾的文字也可能触发。讨论口令前请暂停监听。
- Codex 和飞书桌面端均有成功使用记录。Codex 仍可能在长句听写后核验失败，微信聊天客户端兼容性尚未确认。Codex 桌面卡片只支持部分普通单选题，敏感词过滤有误判和漏判，不能作为授权机制。
- SayFlow 不主动保存录音或正文。运行状态写入 `~/Library/Logs/SayFlow.log`。请勿将聊天内容、日志或个人模型文件提交到仓库。

## 更新与权限

菜单栏 **SF → 检查权限** 可刷新麦克风、辅助功能和模拟按键的状态。刚开启辅助功能后若模拟按键仍不可用，先退出并重新打开 SayFlow。

经常重新构建时，可使用自己的固定代码签名证书，减少重复授权。运行 `security find-identity -p codesigning` 查看钥匙串里的代码签名身份。将所选证书的 40 位 SHA-1 指纹填入下方命令，每次更新都使用同一身份。

```bash
SAYFLOW_SIGN_IDENTITY="替换为证书指纹" ./build.sh
```

首次切换签名可能需要重新授权。指定的身份无效时构建会失败。未设置该变量时仍使用临时签名。请勿提交私钥或钥匙串文件。

## 开发与测试

```bash
.venv/bin/python -m unittest
mkdir -p .build
swiftc -target arm64-apple-macosx14.2 Target.swift Card.swift tests/main.swift -o .build/test
.build/test
```

`Ear.swift` 采集音频，`listen.py` 使用 Silero VAD 断句和 SenseVoice 识别口令，`main.swift` 控制听写和按键，`Target.swift` 核对焦点和选区，`Card.swift` 处理问答卡片。可在构建前放入有权使用的 `models/ready.wav` 自定义唤醒音，默认由脚本合成。

## 许可与第三方组件

[MIT](LICENSE) 适用于本仓库的项目源码。仓库不包含模型权重、第三方应用或预编译安装包。模型和依赖各自遵循上游条款，尤其请在使用或分发模型前核对 [SenseVoiceSmall 模型许可](https://huggingface.co/FunAudioLLM/SenseVoiceSmall)。

- [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx/blob/master/LICENSE) · [模型说明](https://k2-fsa.github.io/sherpa/onnx/sense-voice/pretrained.html)
- [Silero VAD](https://github.com/snakers4/silero-vad/blob/master/LICENSE) · [NumPy](https://numpy.org/doc/stable/license.html)
