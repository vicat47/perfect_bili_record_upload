import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { nodeRedDir } from './flow-test-utils.mjs';

const SENSITIVE_PATTERNS = [
    { name: 'wechat wxid', re: /wxid_[A-Za-z0-9]+/g },
    { name: 'serverchan url', re: /https:\/\/sctapi\.ftqq\.com\/[A-Za-z0-9]+\.send/g },
    { name: 'bearer token', re: /Bearer\s+(?!__)[A-Za-z0-9_!.-]{8,}/g },
    { name: 'bcrypt hash', re: /\$2[aby]\$/g },
    { name: 'private ip', re: /\b(?:10\.\d{1,3}\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3})\b/g },
    { name: 'source path', re: /\/mnt\/record\/OBS\b/g }
];

const SCAN_TARGETS = [
    'flows',
    'global.json',
    'uibuilder',
    'settings.example.js',
    'secrets.example.json',
    'package.json',
    'package-lock.json',
    'README.md',
    'manifest.json'
];

function collectFiles(target) {
    const full = path.join(nodeRedDir, target);
    if (!fs.existsSync(full)) return [];
    const stat = fs.statSync(full);
    if (stat.isFile()) return [full];
    const files = [];
    for (const entry of fs.readdirSync(full, { withFileTypes: true })) {
        files.push(...collectFiles(path.join(target, entry.name)));
    }
    return files;
}

test('node_red production assets contain no real secrets', () => {
    const files = SCAN_TARGETS.flatMap(collectFiles);
    const hits = [];
    for (const file of files) {
        const text = fs.readFileSync(file, 'utf8');
        for (const pattern of SENSITIVE_PATTERNS) {
            pattern.re.lastIndex = 0;
            if (pattern.re.test(text)) {
                hits.push(`${path.relative(nodeRedDir, file)}: ${pattern.name}`);
            }
        }
    }
    assert.deepEqual(hits, []);
});
