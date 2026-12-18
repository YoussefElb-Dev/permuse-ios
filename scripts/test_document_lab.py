"""Source contracts for hosts without a Swift/iOS SDK. Run XCTest for behavior."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / 'Permuse'


def source(stem):
    path = ROOT / (stem + '.swift')
    return path.read_text(encoding='utf-8') if path.is_file() else ''


class DocumentLabContracts(unittest.TestCase):
    def require(self, stem, *markers):
        text = source(stem)
        for marker in markers:
            self.assertTrue(marker in text, f'{stem} missing {marker}')
        for marker in ('URLSession', 'PortalClient', 'UserDefaults', 'temporaryDirectory',
                       'studio.library.threads', 'studio.library.workbench', 'studio.draft'):
            self.assertNotIn(marker, text)

    def test_transcript(self):
        self.require('ConversationExport', 'case pdf', '.docx', '.pptx', '.csv',
                     'UIGraphicsPDFRenderer', 'CTFrameGetVisibleStringRange', 'beginPage()',
                     'thread.messages', '.system', 'csvField')
        for private in ('sharedText', '.instructions', 'privateNotes', 'entry.note'):
            self.assertNotIn(private, source('ConversationExport'))

    def test_office(self):
        self.require('ConversationOffice', 'import ZIPFoundation', 'Archive(', 'addEntry(',
                     '[Content_Types].xml', '_rels/.rels', 'word/document.xml', 'ppt/presentation.xml',
                     'ppt/_rels/presentation.xml.rels', 'slides/slide', 'slideLayouts/slideLayout1.xml',
                     'slideMasters/slideMaster1.xml', 'theme/theme1.xml', 'xml:space="preserve"', '&amp;')

    def test_diff(self):
        self.require('DocumentComparison', '.difference(from:', '.added', '.removed', '.unchanged',
                     'isNewline', 'pages', 'Task.checkCancellation')
        self.require('DocumentLab', '.strikethrough(', '.green', '.red', 'DocumentComparison.')

    def test_personal_knowledge(self):
        self.require('PersonalKnowledge', 'import NaturalLanguage', 'NLEmbedding.sentenceEmbedding',
                     'vector(for:', 'Task.checkCancellation', 'selected.contains', 'projectID', 'threadID',
                     'studio.canAccess', 'studio.bench.files', 'studio.visibleThreads', 'privateNotes',
                     '!studio.ephemeral', '!studio.locked')

    def test_entry_and_revocation(self):
        self.require('DocumentLab', 'struct DocumentLab: View', '@EnvironmentObject', 'Studio',
                     'studio.privacyEpoch', 'studio.locked', 'studio.ephemeral', '.fileExporter(',
                     'Personal Knowledge Base', 'Compare documents', 'Export conversation', '.privacySensitive()')


if __name__ == '__main__':
    unittest.main()
