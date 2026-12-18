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

if __name__ == '__main__':
    unittest.main()
