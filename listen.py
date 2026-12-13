"""Read mono 16 kHz signed PCM from SayFlow. Emit fixed events only."""
import sys
from pathlib import Path

ADDRESSES = ('贾维斯', '贾维思', '贾维丝', '贾威斯', 'jarvis')
TAB_COMMANDS = {'补全', '补拳', '补权', '填充', '采纳', '按tab', '按tab键'}
PREFIXES = tuple(greeting + name for greeting in ('', '嘿', '嗨', 'hey') for name in ADDRESSES)
ALIAS_FILE = Path(sys.prefix).parent / 'tab-aliases.txt'


def aliases(path):
    try:
        lines = path.read_text(encoding='utf-8').splitlines()
    except (OSError, UnicodeError):
        return set()
    return {word for line in lines if (word := line.strip().casefold())
            and len(word) <= 12 and word.isalnum()}


KEY_COMMANDS = {
    '换行':'newline', '撤销':'undo', '全选':'select_all', '取消':'escape',
    '按esc':'escape', '退出听写':'stop_dictation', '结束听写':'stop_dictation',
    '按回车':'send_draft', '回车':'send_draft',
}

CARD_COMMANDS = {
    '检查卡片': 'card_probe', '确认选择': 'card_confirm', '跳过': 'card_skip',
    **{verb+number: 'card_'+str(index)
       for index, numbers in enumerate(('一1', '二2', '三3'), 1)
       for number in numbers for verb in ('选', '选择')},
}


def intent(text):
    text = ''.join(c for c in text.casefold() if c.isalnum()).translate(str.maketrans('賈維認發輸補權鍵納選擇過檢','贾维认发输补权键纳选择过检'))
    if text in {'嘿贾维斯','嗨贾维斯','黑贾维斯','hey贾维斯','heyjarvis'}:
        return 'wake'
    # Keep extra name variants specific to the full send command.
    if text in {'贾威思发送', '贾威丝发送', '甲维斯发送', '加维斯发送', '佳维斯发送'}:
        return 'send_draft'
    for prefix in PREFIXES:
        if text.startswith(prefix):
            command = text[len(prefix):]
            if command in KEY_COMMANDS:
                return KEY_COMMANDS[command]
            if command in CARD_COMMANDS:
                return CARD_COMMANDS[command]
            if command in TAB_COMMANDS or command in aliases(ALIAS_FILE):
                return 'tab'
            if command in aliases(ALIAS_FILE.with_name('complete-send-aliases.txt')):
                return 'complete_send'
            if command == '发送' or command in aliases(ALIAS_FILE.with_name('send-aliases.txt')):
                return 'send_draft'
    return {'确认发送':'send','取消输入':'cancel','重新输入':'retry','结束听写':'stop_dictation'}.get(text)

def run(root):
    import numpy as np
    import sherpa_onnx as so
    config = so.VadModelConfig()
    config.silero_vad.model = str(root/'silero.onnx')
    config.silero_vad.min_silence_duration = 0.55
    config.silero_vad.min_speech_duration = 0.16
    config.silero_vad.max_speech_duration = 6
    vad = so.VoiceActivityDetector(config, buffer_size_in_seconds=10)
    recognizer = so.OfflineRecognizer.from_sense_voice(
        model=str(root/'model.int8.onnx'), tokens=str(root/'tokens.txt'),
        language='zh', num_threads=2)
    print('ready', flush=True)
    while len(frame := sys.stdin.buffer.read(1024)) == 1024:
        vad.accept_waveform(np.frombuffer(frame,dtype='<i2').astype(np.float32)/32768)
        while not vad.empty():
            stream = recognizer.create_stream()
            stream.accept_waveform(16000, vad.front.samples)
            vad.pop()
            recognizer.decode_stream(stream)
            event = intent(stream.result.text)
            if event:
                print(event,flush=True)

if __name__ == '__main__':
    run(Path(sys.argv[1]))
