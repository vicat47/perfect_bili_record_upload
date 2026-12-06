import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {
    splitFlatFlows,
    mergeRepo,
    flowHash,
    buildRedactionState,
    redactValue,
    overlayValue,
    scanSensitive,
    findPlaceholders,
    sanitizeForBackup,
    validateFlows,
    validateRepo
} from '../scripts/node-red-cli.mjs';
import { fixturesDir, nodeRedDir, readJson } from './flow-test-utils.mjs';

function mergeSplit(tabFlows, globalFlow) {
    const repo = {
        tabEntries: tabFlows.map(flow => ({ deployed: flow, redacted: flow })),
        deployedGlobal: globalFlow,
        redactedGlobal: globalFlow
    };
    return mergeRepo(repo, true);
}

function byId(nodes) {
    return new Map(nodes.map(node => [node.id, node]));
}

test('split and merge preserve a small flow set', () => {
    const flat = readJson(path.join(fixturesDir, 'sample-flows.json'));
    const { tabs, tabFlows, globalFlow } = splitFlatFlows(flat);
    assert.equal(tabs.length, 2);
    assert.equal(tabFlows.length, 2);
    assert.equal(globalFlow.configs.length, 2);
    assert.equal(globalFlow.subflows.length, 1);

    const merged = mergeSplit(tabFlows, globalFlow);
    assert.equal(merged.length, flat.length);
    const expected = byId(flat);
    const actual = byId(merged);
    assert.deepEqual([...actual.keys()].sort(), [...expected.keys()].sort());
    for (const [id, node] of expected) {
        assert.deepEqual(actual.get(id), node, `node ${id}`);
    }
});

test('split and merge preserve the repository snapshot', () => {
    const result = validateRepo(nodeRedDir);
    assert.equal(result.problems.length, 0);
    assert.equal(result.tabs, 6);
    assert.equal(result.nodes, 120);
});

test('hash ignores object key order', () => {
    const a = { a: 1, b: { c: 2, d: [3, 4] } };
    const b = { b: { d: [3, 4], c: 2 }, a: 1 };
    assert.equal(flowHash(a), flowHash(b));
});

test('redaction replaces known secrets and overlay restores them', () => {
    const raw = [{
        id: 'secret-node',
        type: 'http request',
        url: 'https://sctapi.ftqq.com/SCT123456789.send',
        target: 'wxid_abc123',
        headers: [{ value: 'Bearer abcdefghijklmnop' }]
    }];
    const state = buildRedactionState({});
    const redacted = redactValue(raw, state);
    const text = JSON.stringify(redacted);
    assert.match(text, /__WECHAT_WXID_1__/);
    assert.match(text, /__SERVERCHAN_URL__/);
    assert.match(text, /__AUTH_TOKEN_1__/);
    assert.equal(scanSensitive(redacted).length, 0);
    assert.equal(findPlaceholders(redacted).size, 3);

    const restored = overlayValue(redacted, state.secrets);
    assert.deepEqual(restored, raw);
});

test('redaction placeholders stay stable when secrets already exist', () => {
    const raw = [{ target: 'wxid_abc123', token: 'Bearer abcdefghijklmnop' }];
    const firstState = buildRedactionState({});
    const first = redactValue(raw, firstState);
    const secondState = buildRedactionState(firstState.secrets);
    const second = redactValue(raw, secondState);
    assert.deepEqual(second, first);
});

test('backup sanitizer removes credentials', () => {
    const input = {
        id: 'tab',
        credentials: { user: 'x', pass: 'y' },
        nodes: [{ id: 'n1', credentials: { token: 'z' }, value: 1 }]
    };
    const output = sanitizeForBackup(input);
    assert.equal(output.credentials, undefined);
    assert.equal(output.nodes[0].credentials, undefined);
    assert.equal(output.nodes[0].value, 1);
    assert.deepEqual(input.credentials, { user: 'x', pass: 'y' });
});

test('invalid fixtures are rejected', () => {
    const fixtures = [
        'duplicate-id.json',
        'dangling-wire.json',
        'bad-function.json',
        'sensitive.json',
        'unknown-z.json'
    ];
    for (const fixture of fixtures) {
        const flows = readJson(path.join(fixturesDir, fixture));
        const result = validateFlows(flows, { redactedFlows: flows });
        assert.ok(result.problems.length > 0, `${fixture} should fail: ${result.problems.join('; ')}`);
    }
});

test('manifest live hashes match overlay when local secrets are present', () => {
    const secretsFile = path.join(nodeRedDir, 'secrets.local.json');
    if (!fs.existsSync(secretsFile)) return;
    const manifest = readJson(path.join(nodeRedDir, 'manifest.json'));
    const secrets = readJson(secretsFile).values;
    const deploymentFile = path.join(nodeRedDir, 'deployment.local.json');
    const deployment = fs.existsSync(deploymentFile) ? readJson(deploymentFile).values : {};
    for (const tab of manifest.tabs) {
        const flow = overlayValue(readJson(path.join(nodeRedDir, tab.file)), secrets, deployment);
        assert.equal(flowHash(flow), tab.liveHash, tab.label);
    }
    const globalFlow = overlayValue(readJson(path.join(nodeRedDir, 'global.json')), secrets, deployment);
    assert.equal(flowHash(globalFlow), manifest.global.liveHash);
});
