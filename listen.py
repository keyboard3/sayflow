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
    '允许执行':'bridge_allow', '拒绝执行':'bridge_deny',
    '检查审批':'bridge_probe', '批准':'bridge_allow', '拒绝':'bridge_deny',
    '检查卡片': 'card_probe', '确认选择': 'card_confirm', '跳过': 'card_skip',
    **{verb+number: 'card_'+str(index)
       for index, numbers in enumerate(('一1', '二2', '三3'), 1)
       for number in numbers for verb in ('选', '选择')},
}


def normalized(text):
    return ''.join(c for c in text.casefold() if c.isalnum()).translate(str.maketrans('賈維認發輸補權鍵納選擇過檢審準絕許執','贾维认发输补权键纳选择过检审准绝许执'))

# Small tone-independent pronunciation lexicon for the address only.
# Do not apply fuzzy matching to verbs, negation or the rest of the sentence.
SYLLABLE = {char: sound for sound, chars in (
    ('jia','贾甲佳加嘉'), ('jiao','教叫'),
    ('wei','维威卫韦'), ('si','斯思丝司'), ('shi','是师士')
) for char in chars}
BRIDGE_ACTIONS = {word:event for word,event in CARD_COMMANDS.items() if event.startswith('bridge_')}


def addressed(text):
    greeting = next((g for g in ('嘿','嗨','hey','黑') if text.startswith(g)), '')
    rest = text[len(greeting):]
    if rest.startswith('jarvis'):
        return greeting, rest[6:]
    if len(rest) < 3:
        return None
    first, middle, last = (SYLLABLE.get(c) for c in rest[:3])
    if first in ('jia','jiao') and middle == 'wei' and last in ('si','shi'):
        return greeting, rest[3:]
    return None


def intent(text):
    text = normalized(text)
    parts = addressed(text)
    if parts:
        greeting, command = parts
        if greeting and not command:
            return 'wake'
        if greeting != '黑' and command in BRIDGE_ACTIONS:
            return BRIDGE_ACTIONS[command]
        if greeting != '黑' and command == '发送':
            return 'send_draft'
    for prefix in PREFIXES:
        if text.startswith(prefix):
            command = text[len(prefix):]
            if command in KEY_COMMANDS:
                return KEY_COMMANDS[command]
            if command in CARD_COMMANDS and command not in BRIDGE_ACTIONS:
                return CARD_COMMANDS[command]
            if command in TAB_COMMANDS or command in aliases(ALIAS_FILE):
                return 'tab'
            if command in aliases(ALIAS_FILE.with_name('complete-send-aliases.txt')):
                return 'complete_send'
            if command == '发送' or command in aliases(ALIAS_FILE.with_name('send-aliases.txt')):
                return 'send_draft'
    return {'确认发送':'send','取消输入':'cancel','重新输入':'retry','结束听写':'stop_dictation'}.get(text)


def retry_event(text, second):
    # A name mistranscription is never sufficient to authorize an action.
    word = normalized(text)
    # Only retry a whole short send candidate. Never execute a near miss alone.
    candidate = addressed(word.replace('为', '维', 1))
    if candidate and candidate[0] != '黑' and candidate[1] in ('发送', '发素'):
        return 'send_draft' if intent(second()) == 'send_draft' else None
    if word.startswith('教育师'):
        action = BRIDGE_ACTIONS.get(word[3:])
        if action and intent(second()) == action:
            return action
    return None


class Jarvis:
    def __init__(self, root):
        import ctypes as ct
        lib = root.resolve().parents[1] / 'Frameworks' / 'libwake.dylib'
        if root == Path('models'):
            lib = Path('.build/libwake.dylib').resolve()
        self.lib = ct.CDLL(str(lib))
        self.lib.wake_open.argtypes = [ct.c_char_p]
        self.lib.wake_open.restype = ct.c_void_p
        self.lib.wake_frame.argtypes = [ct.c_void_p, ct.c_void_p]
        self.lib.wake_close.argtypes = [ct.c_void_p]
        self.lib.wake_close.restype = None
        self.ptr = self.lib.wake_open(bytes(root / 'jarvis'))
        if not self.ptr:
            raise RuntimeError('Jarvis model unavailable')

    def step(self, samples):
        return self.lib.wake_frame(self.ptr, samples.ctypes.data)

    def close(self):
        self.lib.wake_close(self.ptr)


class WakeGate:
    def __init__(self):
        self.last = -32000

    def accept(self, event, position, start):
        # A late transcript overlapping a fast wake must not become a second action.
        if start <= self.last:
            return False
        if event == 'wake':
            if position - self.last < 24000:
                return False
            self.last = position
        return True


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
    def decode(audio):
        stream = recognizer.create_stream()
        stream.accept_waveform(16000, audio)
        recognizer.decode_stream(stream)
        return stream.result.text

    try:
        jarvis = Jarvis(root) if (root/'jarvis').is_dir() else None
    except (OSError, RuntimeError, AttributeError):
        jarvis = None
    if (root/'jarvis').is_dir():
        print('dual' if jarvis else 'fallback', flush=True)
    gate = WakeGate()
    position = 0
    print('ready', flush=True)
    while len(frame := sys.stdin.buffer.read(1024)) == 1024:
        samples = np.frombuffer(frame,dtype='<i2').astype(np.float32)/32768
        position += len(samples)
        hit = jarvis.step(samples) if jarvis else 0
        if hit < 0:
            jarvis.close()
            jarvis = None
            print('fallback', flush=True)
        vad.accept_waveform(samples)
        while not vad.empty():
            start = vad.front.start
            audio = np.asarray(vad.front.samples, dtype=np.float32).copy()
            vad.pop()
            text = decode(audio)
            event = intent(text) or retry_event(text, lambda: decode(np.pad(audio,(3200,4800))))
            if event and gate.accept(event, position, start):
                print(event,flush=True)
        if hit == 1 and gate.accept('wake', position, position):
            print('wake',flush=True)
    if jarvis:
        jarvis.close()

if __name__ == '__main__':
    run(Path(sys.argv[1]))
