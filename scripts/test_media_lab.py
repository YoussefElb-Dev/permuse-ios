"""Executable source integration checks for hosts without the iOS SDK."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1] / 'Permuse'


class MediaLabContracts(unittest.TestCase):
    def requires(self, name, *tokens):
        path = ROOT / (name + '.swift')
        self.assertTrue(path.is_file(), name)
        source = path.read_text(encoding='utf-8')
        for token in tokens:
            self.assertTrue(token in source, f'{name}: missing {token}')
        self.assertNotIn('URLSession.', source)

    def test_paste(self):
        self.requires('ChatPhotoImport', 'Paste screenshot', 'loadFileRepresentation',
                      'ImageStudioMedia.photoLimit', 'ImagePrompt.prepare', 'try target.append',
                      'studio.privacyEpoch', 'target.remaining')

    def test_draft(self):
        self.requires('ChatPhotoViews', 'DraftPhotoLayout', 'Move earlier', 'Move later',
                      'Photo caption', 'studio.draft =', 'studio.privacyEpoch')
        self.requires('DraftPhotoLayout', 'swapAt', 'remove(at:', '100_000', 'Photo captions:')
        self.requires('MediaCaptureTools', 'DraftPhotoLayout')

    def test_gallery(self):
        self.requires('MediaLab', 'struct MediaLab: View', 'studio.thread?.messages', 'entry.photoIDs',
                      'entry.upload', 'studio.photoData', 'studio.privacyEpoch', '!studio.locked',
                      '!studio.ephemeral', 'studio.library.lastThread', 'phase == .background',
                      'PDFDocument(data:', 'protectedProjects')

    def test_spreadsheet(self):
        self.requires('MediaLab', 'MediaTableEditor(scope: scope)')
        self.requires('MediaTableEditor', 'VNRecognizeTextRequest', 'boundingBox', 'TextField(',
                      'fileExporter', '.commaSeparatedText', '!scope.temporary', '!scope.protected',
                      'scope.append', 'ImageStudioPhoto.self', 'Task.checkCancellation()')

    def test_audio(self):
        self.requires('MediaLab', 'MediaAudioReview(scope: scope)')
        self.requires('MediaAudioReview', 'SFSpeechURLRecognitionRequest',
                      'supportsOnDeviceRecognition', 'requiresOnDeviceRecognition = true',
                      'stopAccessingSecurityScopedResource', 'requestAuthorization',
                      'scope.append', '.cancel()', 'isFinal', 'AVAudioFile', 'TextEditor')

    def test_image_tree(self):
        self.requires('ImageStudioGallery', 'var parentID: UUID?', 'parentID: parentID')
        self.requires('ImageStudioSession', 'parentID: parentID', 'studio.privacyEpoch')
        self.requires('ImageStudioView', 'ImageStudioTree', 'parentID:', 'Variation', 'Edit this image')
        self.requires('ImageStudioTree', 'visited.insert', 'depth', 'parentID')

    def test_review_reset_and_caption_followups(self):
        self.requires('MediaLab', 'struct MediaReviewGuard', 'MediaScope(studio) != scope')
        for name in ['MediaAudioReview', 'MediaTableEditor']:
            self.requires(name, 'MediaReviewGuard(scope: scope)')
        self.requires('DraftPhotoLayout', 'trailingText')


if __name__ == '__main__':
    unittest.main()
