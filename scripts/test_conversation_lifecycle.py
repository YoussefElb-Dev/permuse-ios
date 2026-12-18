"""Structural checks for Windows. Behavioral coverage lives in XCTest."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1] / 'Permuse'


def source(name):
    path = ROOT / (name + '.swift')
    return path.read_text(encoding='utf8') if path.exists() else ''


class LifecycleContract(unittest.TestCase):
    def requires(self, name, *tokens):
        text = source(name)
        for token in tokens:
            self.assertTrue(token in text, f'{name}: missing {token}')

    def test_separate_reversible_store(self):
        self.requires('Core/Library', 'var shelved: [ShelvedConversation]? = nil')
        self.requires('Core/ConversationLifecycle', 'threads.remove(at:', 'draftPhotos?',
                      'draftUploads?', 'privateNotes?', 'clips.removeAll', 'func restoreConversation',
                      'threads.append(', 'suspendedBranch')
        self.requires('BackupScope', 'library.threads.filter')
        self.assertNotIn('shelved', source('BackupScope'))
        self.requires('HistoryView', 'studio.visibleThreads.filter')


    def test_expiry_is_opt_in_and_purge_is_separate(self):
        self.requires('Core/Library', 'var expiresAt: Date? = nil')
        self.requires('Core/ConversationLifecycle', 'deadline <= now', 'item.shelf == .trash',
                      'thread.expiresAt = nil', 'func purgeConversation', 'func trashArchive')


    def test_reclaim_is_reference_based(self):
        self.requires('Storage', 'allConversationFiles', 'subtracting(', '.isRegularFile',
                      'isSymbolicLink', 'Recovery', 'func storageReport', 'func removePurgedFiles',
                      'draftPhotos', 'draftUploads', 'shelved', 'try read() ==')
        self.assertNotIn('where url.lastPathComponent.hasPrefix("draft-")', source('Storage'))


    def test_studio_stages_before_commit_and_checks_access(self):
        self.requires('StudioLifecycle', '!locked', '!ephemeral', '!recoveryNeeded', 'canAccess(',
                      'working', 'persist()', 'func runConversationExpiry', 'protectedProjects',
                      'func purgeDeleted', 'func archiveConversation', 'func moveToRecentlyDeleted')
        s = source('StudioLifecycle')
        self.assertLess(s.index('try disk.save(candidate)'), s.index('publishLifecycle(candidate)'))
        self.assertLess(s.index('publishLifecycle(candidate)'), s.index('disk.removePurgedFiles'))


    def test_history_replaces_irreversible_delete(self):
        self.requires('HistoryView', 'archiveConversation', 'moveToRecentlyDeleted', 'ConversationStorageView',
                      'setConversationExpiry', 'Recently Deleted', 'ConversationShelfView')
        self.assertNotIn('studio.deleteThread(', source('HistoryView'))
        self.requires('ConversationStorageView', 'confirmationDialog', 'Permanently delete',
                      'restoreShelved', 'purgeDeleted', 'storageReport', 'reclaimableBytes', 'visibleShelf')


if __name__ == '__main__':
    unittest.main()
