// Static iOS wiring guard, not a substitute for PortableBackupTests on an Apple host.
import assert from 'node:assert/strict';
import {existsSync, readFileSync} from 'node:fs';
import test from 'node:test';
const source = name => {
    const url = new URL(`../Permuse/${name}.swift`, import.meta.url);
    return existsSync(url) ? readFileSync(url,'utf8') : '';
};
const store = source('BackupSettings');
test('opt-in settings require both app-local ciphertext and a dedicated device-only vault', () => {
    assert.ok(store.includes('KeychainVault(service:'), 'no backup-specific device vault');
    assert.match(store, /AES\.GCM\.open/);
    assert.match(store, /AES\.GCM\.seal[\s\S]*\.write\(to: file, options: \[\.atomic, \.completeFileProtection\]/);
    assert.match(store, /isExcludedFromBackup = true/);
    assert.match(store, /vault\.remove/);
    assert.doesNotMatch(store, /UserDefaults|AppStorage|print\(/);
});
const files = source('BackupFolder');
test('only immutable authenticated snapshots enter and leave the selected folder', () => {
    assert.ok(files.includes('BackupEnvelope.seal('), 'missing encrypted writer');
    assert.match(files, /DriveAccess\.using/);
    assert.match(files, /coordinate\(writingItemAt:[\s\S]*try authorize\(\)[\s\S]*\.withoutOverwriting/);
    assert.match(files, /DriveAccess\.descendant/);
    assert.match(files, /BackupScope\.boundedFile[\s\S]*BackupEnvelope\.maxFile/);
    assert.match(files, /BackupScope\.open/);
    assert.doesNotMatch(files, /removeItem|replaceItem|restoreCopies|disk\.save/);
});
const runner = source('BackupAutomation');
test('foreground only; no implicit import; stale state invalidates publication', () => {
    assert.ok(runner.includes('scenePhase'), 'missing scene-aware trigger');
    assert.match(runner, /\.active/);
    assert.match(runner, /isProtectedDataAvailable/);
    assert.match(runner, /\.reviewBackup\(/);
    assert.match(runner, /\.authorizeBackup\(/);
    assert.match(runner, /\.cancel\(\)/);
    assert.doesNotMatch(runner, /restoreCopies|\.commit\(|BGTask|URLSession|UserDefaults/);
});
const panel = source('BackupPanel') + source('BackupFolderPanel');
test('folder selection and incoming copies require separate explicit confirmation', () => {
    assert.ok(panel.includes('[.folder]'), 'missing user-selected folder');
    assert.match(panel, /\.enable\(studio, review:/);
    assert.match(panel, /\.preview\(name, studio:/);
    assert.match(panel, /conflictingThreads/);
    assert.match(panel, /Keep local/);
    assert.match(panel, /\.disable\(studio\)/);
    assert.match(panel, /\.restoreCopies\(/);
});
test('incoming conflict review still goes through the app restore transaction and is bound to its grant', () => {
    const workflow = source('BackupWorkflow');
    assert.ok(runner.includes('func authorizeImport('), 'no reauthorization of the reviewed incoming version');
    assert.match(panel, /authorizeImport\([\s\S]*studio\.restoreCopies\(/);
    assert.match(workflow, /try review\.plan\.commit\(to: disk\)/);
    assert.match(workflow, /try backupState\(\) == review\.state/);
});
