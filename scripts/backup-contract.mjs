// Independent format vector and crash-boundary probe, NOT a substitute for iOS XCTest/APFS.
// Uses synthetic files in a fresh directory only. No providers or network.
import assert from 'node:assert/strict';
import {createDecipheriv, pbkdf2Sync} from 'node:crypto';
import * as fs from 'node:fs';
import {spawnSync} from 'node:child_process';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import test from 'node:test';

const script = fileURLToPath(import.meta.url);
if (process.argv[2] === '--worker') {
    const [folder, stop] = process.argv.slice(3);
    function checkpoint(point) { if (stop === point) process.exit(73); }
    fs.writeFileSync(join(folder,'protected-stage-model'), 'new bytes', {flag:'wx'});
    checkpoint('staged');
    fs.linkSync(join(folder,'protected-stage-model'), join(folder,'new-blob'));
    checkpoint('linked');
    fs.writeFileSync(join(folder,'candidate'), JSON.stringify(['old-blob','new-blob']), {flag:'wx'});
    checkpoint('candidate');
    fs.renameSync(join(folder,'candidate'), join(folder,'manifest'));
    checkpoint('published');
    process.exit(0);
}

const vector = Buffer.from('UE1CQUNLMDEHBwcHBwcHBwcHBwcHBwcHCQkJCQkJCQkJCQkJzZ6pJykrneHNFlF5KVPj3F3Oj7OcbX393AkEaNnROA==','base64');
function open(bytes,pass) {
    assert.equal(bytes.subarray(0,8).toString(),'PMBACK01');
    const key = pbkdf2Sync(pass,bytes.subarray(8,24),600000,32,'sha256');
    const decrypt = createDecipheriv('aes-256-gcm',key,bytes.subarray(24,36));
    decrypt.setAAD(bytes.subarray(0,24)); decrypt.setAuthTag(bytes.subarray(-16));
    return Buffer.concat([decrypt.update(bytes.subarray(36,-16)),decrypt.final()]);
}
test('AES-GCM fixture, wrong passphrase, altered version/salt/nonce/ciphertext/tag', () => {
    assert.equal(open(vector,'fixture passphrase').toString(),'fixture payload');
    assert.throws(() => open(vector,'incorrect fixture'));
    for (const i of [0,8,24,36,vector.length-1]) {
        const changed = Buffer.from(vector); changed[i] ^= 1;
        assert.throws(() => open(changed,'fixture passphrase'));
    }
});
for (const stop of ['staged','linked','candidate','published']) {
    test(`hard-link + atomic rename model: process exits at ${stop}`, () => {
        const dir = fs.mkdtempSync(join(process.env.TMPDIR || tmpdir(),'permuse-backup-contract-'));
        try {
            fs.writeFileSync(join(dir,'old-blob'),'old bytes'); fs.writeFileSync(join(dir,'manifest'),'["old-blob"]');
            const child = spawnSync(process.execPath,[script,'--worker',dir,stop],{encoding:'utf8'});
            assert.equal(child.status,73,child.stderr);
            const manifest = JSON.parse(fs.readFileSync(join(dir,'manifest'),'utf8'));
            assert.deepEqual(manifest,stop === 'published' ? ['old-blob','new-blob'] : ['old-blob']);
            assert.equal(fs.readFileSync(join(dir,'old-blob'),'utf8'),'old bytes');
            if (stop === 'published') assert.equal(fs.readFileSync(join(dir,'new-blob'),'utf8'),'new bytes');
        } finally { fs.rmSync(dir,{recursive:true,force:true}); }
    });
}
