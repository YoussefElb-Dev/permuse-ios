"""Transport inventory: every app-created URLSession must pass the local-only gate."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1] / 'Permuse'

class SafetyTests(unittest.TestCase):
    def test_transport_inventory(self):
        missing = []
        for file in ROOT.rglob('*.swift'):
            text = file.read_text(encoding='utf-8')
            for match in re.finditer(r'URLSession(?:\(|\.shared)', text):
                if 'try RequestPolicy.checkNetwork()' not in text[max(0,match.start()-1100):match.start()]:
                    missing.append(file.name)
        self.assertEqual(missing, [])

    def test_main_send_gate_and_outbox(self):
        studio = (ROOT / 'Studio.swift').read_text(encoding='utf-8')
        send = studio.split('private func send(retrying', 1)[1].split('private func accept', 1)[0]
        for marker in ['try RequestPolicy.checkNetwork()', 'try checkChatLimit(', 'try validateShield(', 'checkOutbox(']:
            self.assertIn(marker, send)
            self.assertLess(send.index(marker), send.index('try disk.storeUpload'))
        self.assertIn('NWPathMonitor()', (ROOT / 'OutgoingReview.swift').read_text(encoding='utf-8'))

if __name__ == '__main__':
    unittest.main()
