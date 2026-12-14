import unittest
from listen import intent, retry_event

class Intent(unittest.TestCase):
    def test_direct_send_second_pass(self):
        for text in ('贾为斯发送', '贾维丝发素'):
            self.assertIsNone(intent(text))
            self.assertEqual(retry_event(text, lambda:'贾维斯发送'), 'send_draft')
            for other in (text, '确认发送', '贾维斯不要发送', '贾维斯批准'):
                self.assertIsNone(retry_event(text, lambda:other))
        for text in ('不要发送', '贾为斯不发送', '贾维丝发素吗', '贾为斯发送给他', '贾为斯批准'):
            self.assertIsNone(retry_event(text, lambda:self.fail('unexpected retry')))

    def test_bridge(self):
        for phrase, event in [('贾维斯，检查审批','bridge_probe'), ('贾维斯允许执行','bridge_allow'),
                              ('賈維斯允許執行','bridge_allow'), ('贾维斯，拒绝执行','bridge_deny'), ('贾维斯批准','bridge_allow'),
                              ('賈維斯拒絕','bridge_deny'), ('Jarvis 批准','bridge_allow')]:
            self.assertEqual(intent(phrase), event)
        for phrase in ('同意','批准','贾维斯不准','贾维斯不允许执行','贾维斯别批准','贾维斯允许执行吗',
                       '贾维斯拒绝执行吗','贾维斯允许','允许执行','确认发送','贾维斯发送','贾维斯不要批准','贾维斯批准全部','请贾维斯拒绝'):
            self.assertFalse((intent(phrase) or '').startswith('bridge_'))

    def test_calibrated_commands(self):
        for phrase in ('嗨贾威斯','嘿贾维思','嘿加维斯','嘿贾维是'):
            self.assertEqual(intent(phrase),'wake')
        self.assertEqual(intent('教维是检查审批'),'bridge_probe')
        self.assertEqual(intent('贾维是拒绝执行'),'bridge_deny')
        for name in ('教卫师','贾维是','教维是','佳威思','甲维丝'):
            self.assertEqual(intent('嘿'+name),'wake')
            self.assertEqual(intent(name+'批准'),'bridge_allow')
            self.assertEqual(intent(name+'拒绝执行'),'bridge_deny')
            for suffix in ('不准','别批准','凭证','批准吗','不允许执行','先不要批准'):
                self.assertIsNone(intent(name+suffix))
        for word in ('教务室批准','嘿教务室','贾维斯凭证','教育师允许执行'):
            self.assertIsNone(intent(word))
        for word in ('教育师批准',):
            self.assertIsNone(intent(word))
            self.assertIsNone(retry_event(word, lambda:word))
            self.assertIsNone(retry_event(word, lambda:'贾维斯拒绝'))
            self.assertEqual(retry_event(word, lambda:'贾维斯批准'),'bridge_allow')
        for word in ('教卫师不准','教卫师不要批准','贾维斯不允许执行','嘿贾维斯别批准'):
            self.assertIsNone(retry_event(word, lambda:'贾维斯批准'))

    def test_wake(self):
        for phrase in ('嘿，贾维斯。','嗨賈維斯','Hey Jarvis'):
            self.assertEqual(intent(phrase),'wake')
    def test_commands(self):
        for phrase, result in [('确认发送','send'),('取消输入','cancel'),('重新输入','retry'),('贾维斯，补全','tab'),('贾维斯按 Tab 键','tab')]:
            self.assertEqual(intent(phrase),result)
    def test_not_commands(self):
        for phrase in ('不要确认发送','如何确认发送','通过','Tab','批准本次','发给小王','请帮我补全这句'):
            self.assertIsNone(intent(phrase))

    def test_completion_aliases(self):
        for phrase in ('贾维斯补拳', '嘿，贾维斯补权。', '嗨，贾维斯填充', '贾维斯采纳',
                       'Jarvis 按 TAB', '贾维思补全', '賈維斯按 Tab 鍵', 'Hey Jarvis 補全'):
            self.assertEqual(intent(phrase), 'tab', phrase)

    def test_completion_requires_whole_phrase(self):
        for phrase in ('补全','采纳','填充','贾维斯不要补全','贾维斯补全并发送','如何让贾维斯补全'):
            self.assertIsNone(intent(phrase), phrase)

    def test_spoken_variants(self):
        for phrase in ('贾维斯不全','贾维斯按 tap 键','贾维斯按 TAP'):
            self.assertEqual(intent(phrase),'tab',phrase)
        for phrase in ('贾维斯不全是这样','不全','按 tap 键','贾维斯','贾维斯不确认发送'):
            self.assertNotEqual(intent(phrase),'tab',phrase)

    def test_hermes_send(self):
        for name in ('佳维思', '贾维是', '教卫师', '贾威思', '贾威丝', '甲维斯', '加维斯', '佳维斯'):
            self.assertEqual(intent(name+'，发送。'), 'send_draft')
            for suffix in ('别发送', '发送给他', '补全发送', '发送吗'):
                self.assertIsNone(intent(name+suffix))

    def test_direct_and_combined(self):
        for phrase in ('贾维斯发送','嘿，贾维斯，发送。','Jarvis 發送'):
            self.assertEqual(intent(phrase),'send_draft',phrase)
        for verb in ('补全','补拳','不全','补权','采纳','填充','股权'):
            self.assertEqual(intent('贾维斯'+verb+'发送'),'complete_send')
        for phrase in ('发送','补全发送','贾维斯别发送','贾维斯发送给他','贾维斯取消发送','贾维斯批准发送','贾维斯不要补全发送'):
            self.assertIsNone(intent(phrase),phrase)
        self.assertEqual(intent('确认发送'),'send')
        self.assertEqual(intent('贾维斯补全'),'tab')

    def test_card_commands(self):
        for i, number in enumerate('一二三', 1):
            for phrase in ('贾维斯选'+number, '贾维斯，选择'+str(i), '嘿，賈維斯選擇'+number):
                self.assertEqual(intent(phrase), 'card_'+str(i))
        self.assertEqual(intent('贾维斯确认选择'), 'card_confirm')
        self.assertEqual(intent('贾维斯检查卡片'), 'card_probe')
        self.assertEqual(intent('贾维斯跳过'), 'card_skip')
        for phrase in ('选二','贾维斯选一还是二','贾维斯不要选二','贾维斯选12','贾维斯批准选择','贾维斯选一并确认'):
            self.assertIsNone(intent(phrase))

    def test_inline_keys(self):
        for phrase, event in [('换行','newline'), ('全选','select_all'), ('撤销','undo'),
                              ('取消','escape'), ('按回车','send_draft'), ('按 Esc','escape')]:
            self.assertEqual(intent('贾维斯'+phrase), event)
            self.assertIsNone(intent(phrase))
            self.assertIsNone(intent('贾维斯不要'+phrase))
        self.assertEqual(intent('结束听写'),'stop_dictation')

    def test_unified_voice_send(self):
        for text in ('贾维斯发送', '贾维斯，发送。', 'Jarvis 发送', '嘿，贾维斯发送'):
            self.assertEqual(intent(text), 'send_draft')
        self.assertEqual(intent('确认发送'), 'send')
        for text in ('贾维斯先别发送', '我说贾维斯发送', '确认发送了吗'):
            self.assertIsNone(intent(text))

class DualWake(unittest.TestCase):
    def test_overlap(self):
        from listen import WakeGate
        gate = WakeGate()
        self.assertTrue(gate.accept('wake', 15000, 15000))
        for event in ('wake','bridge_allow','send_draft','complete_send'):
            self.assertFalse(gate.accept(event,22000,2000))
        self.assertFalse(gate.accept('wake',31000,31000))
        self.assertTrue(gate.accept('send',40000,30000))
        self.assertTrue(gate.accept('wake',58000,45000))

    def test_asr_first(self):
        from listen import WakeGate
        gate = WakeGate()
        self.assertTrue(gate.accept('wake',20000,0))
        self.assertFalse(gate.accept('wake',20000,20000))
