import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { scanSensitive, validateRepo } from '../scripts/node-red-cli.mjs';
import { nodeRedDir, readJson } from './flow-test-utils.mjs';

test('repository flow assets pass static validation', () => {
    const result = validateRepo(nodeRedDir);
    assert.equal(result.problems.length, 0);
    assert.equal(result.tabs, 6);
    assert.equal(result.nodes, 120);
});

test('redacted repository assets contain no real sensitive values', () => {
    const files = [
        path.join(nodeRedDir, 'global.json'),
        ...fs.readdirSync(path.join(nodeRedDir, 'flows')).map(file => path.join(nodeRedDir, 'flows', file))
    ];
    for (const file of files) {
        const hits = scanSensitive(readJson(file));
        assert.deepEqual(hits, [], path.basename(file));
    }
});

test('secrets example only contains placeholders', () => {
    const example = readJson(path.join(nodeRedDir, 'secrets.example.json'));
    assert.ok(example.values);
    for (const value of Object.values(example.values)) {
        assert.match(String(value), /^<.*>$/);
    }
    assert.deepEqual(scanSensitive(example), []);
});

test('production tab metadata is stable', () => {
    const manifest = readJson(path.join(nodeRedDir, 'manifest.json'));
    const production = manifest.tabs.find(tab => tab.id === '478da32c6371f90c');
    assert.ok(production);
    assert.equal(production.label, 'biliup 直传 v2');
    assert.equal(manifest.tabs.length, 6);
    assert.equal(manifest.counts.nodes, 120);
});

test('settings example has no real bcrypt hash or credential secret', () => {
    const text = fs.readFileSync(path.join(nodeRedDir, 'settings.example.js'), 'utf8');
    assert.match(text, /<bcrypt-hash>/);
    assert.doesNotMatch(text, /\$2[aby]\$/);
    assert.doesNotMatch(text, /credentialSecret\s*:\s*['"][^<]/);
});

test('uibuilder source is present', () => {
    const dir = path.join(nodeRedDir, 'uibuilder', 'biliup', 'src');
    for (const file of ['index.html', 'index.js', 'index.css']) {
        assert.ok(fs.existsSync(path.join(dir, file)), file);
    }
});
