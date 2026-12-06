import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { splitFlatFlows, loadRepo, mergeRepo } from '../scripts/node-red-cli.mjs';
import { fixturesDir, nodeRedDir, repoRoot, readJson } from './flow-test-utils.mjs';

const CLI = path.join(nodeRedDir, 'scripts', 'node-red-cli.mjs');
const FIXTURE = path.join(fixturesDir, 'deploy-flows.json');
const PLACEHOLDER_FIXTURE = path.join(fixturesDir, 'deploy-placeholder.json');

function runCli(args, options = {}) {
    return new Promise((resolve, reject) => {
        const child = spawn(process.execPath, [CLI, ...args], {
            cwd: repoRoot,
            env: {
                ...process.env,
                NODE_RED_USERNAME: 'admin',
                NODE_RED_PASSWORD: 'secret',
                ...(options.env || {})
            }
        });
        let output = '';
        child.stdout.on('data', chunk => { output += chunk; });
        child.stderr.on('data', chunk => { output += chunk; });
        child.on('error', reject);
        child.on('close', status => resolve({ status, output }));
    });
}

async function makeRepo(fixture) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'nodered-deploy-'));
    const result = await runCli(['export', '--from-file', fixture, '--dir', dir]);
    assert.equal(result.status, 0, result.output);
    return dir;
}

function writeJson(file, value) {
    fs.writeFileSync(file, JSON.stringify(value, null, 2) + '\n', 'utf8');
}

function tabFile(dir, label) {
    const manifest = readJson(path.join(dir, 'manifest.json'));
    const tab = manifest.tabs.find(item => item.label === label);
    assert.ok(tab, label);
    return path.join(dir, tab.file);
}

function editNode(dir, label, nodeId, patch) {
    const file = tabFile(dir, label);
    const flow = readJson(file);
    const node = flow.nodes.find(item => item.id === nodeId);
    assert.ok(node, nodeId);
    Object.assign(node, patch);
    writeJson(file, flow);
}

function nodeValue(flows, id, key) {
    const node = flows.find(item => item.id === id);
    return node ? node[key] : undefined;
}

function readBody(req) {
    return new Promise((resolve, reject) => {
        let body = '';
        req.on('data', chunk => { body += chunk; });
        req.on('end', () => resolve(body));
        req.on('error', reject);
    });
}

function sendJson(res, status, value) {
    res.writeHead(status, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify(value));
}

async function startServer(initialFlows) {
    const state = {
        liveFlows: JSON.parse(JSON.stringify(initialFlows)),
        puts: [],
        failPutId: null,
        failOnce: false
    };
    const server = http.createServer(async (req, res) => {
        const url = new URL(req.url, 'http://127.0.0.1');
        if (req.method === 'POST' && url.pathname === '/auth/token') {
            const body = new URLSearchParams(await readBody(req));
            if (body.get('username') === 'admin' && body.get('password') === 'secret' && body.get('scope') === '*') {
                return sendJson(res, 200, { access_token: 'test-token' });
            }
            return sendJson(res, 403, { code: 'forbidden' });
        }
        if (req.headers.authorization !== 'Bearer test-token') {
            return sendJson(res, 401, { code: 'unauthorized' });
        }
        if (req.method === 'GET' && url.pathname === '/flows') {
            return sendJson(res, 200, { rev: 'test-rev', flows: state.liveFlows });
        }
        if (req.method === 'GET' && (url.pathname === '/flow/global' || url.pathname.startsWith('/flow/'))) {
            const id = url.pathname === '/flow/global' ? 'global' : decodeURIComponent(url.pathname.slice('/flow/'.length));
            const { tabFlows, globalFlow } = splitFlatFlows(state.liveFlows);
            if (id === 'global') return sendJson(res, 200, globalFlow);
            const flow = tabFlows.find(item => item.id === id);
            if (!flow) return sendJson(res, 404, { code: 'not_found' });
            return sendJson(res, 200, flow);
        }
        if (req.method === 'PUT' && url.pathname.startsWith('/flow/')) {
            const id = url.pathname === '/flow/global' ? 'global' : decodeURIComponent(url.pathname.slice('/flow/'.length));
            const body = JSON.parse(await readBody(req));
            state.puts.push({ method: 'PUT', path: url.pathname, body });
            if (state.failPutId === id && state.failOnce) {
                state.failOnce = false;
                return sendJson(res, 500, { code: 'forced_failure' });
            }
            if (id === 'global') {
                const subflowIds = new Set(state.liveFlows.filter(n => n.type === 'subflow').map(n => n.id));
                const next = state.liveFlows.filter(n => n.type === 'tab' || (n.z && !subflowIds.has(n.z)));
                next.push(...(body.configs || []));
                for (const subflow of body.subflows || []) {
                    const { nodes, configs, ...definition } = subflow;
                    next.push(definition, ...(nodes || []), ...(configs || []));
                }
                state.liveFlows = next;
            } else {
                state.liveFlows = state.liveFlows.filter(n => n.z !== id && n.id !== id);
                const tabNode = { type: 'tab', id, label: body.label };
                for (const key of ['disabled', 'info', 'env']) {
                    if (body[key] !== undefined) tabNode[key] = body[key];
                }
                const nodes = [tabNode, ...(body.nodes || []), ...(body.configs || [])]
                    .map(n => n.type === 'tab' ? n : { ...n, z: id });
                state.liveFlows.push(...nodes);
            }
            return sendJson(res, 200, { id });
        }
        sendJson(res, 404, { code: 'not_found' });
    });
    await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
    const address = server.address();
    return { server, state, url: `http://127.0.0.1:${address.port}` };
}

async function closeServer(server) {
    if (typeof server.closeAllConnections === 'function') server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
}

test('API export matches the repository snapshot when local secrets exist', async (t) => {
    const secretsFile = path.join(nodeRedDir, 'secrets.local.json');
    if (!fs.existsSync(secretsFile)) return;
    const repo = loadRepo(nodeRedDir);
    const live = mergeRepo(repo, true);
    const { server, url } = await startServer(live);
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'nodered-export-snapshot-'));
    t.after(async () => { await closeServer(server); fs.rmSync(dir, { recursive: true, force: true }); });

    const result = await runCli(['export', '--from-api', '--base-url', url, '--dir', dir]);
    assert.equal(result.status, 0, result.output);
    const exported = loadRepo(dir);
    const merged = mergeRepo(exported, true);
    const expected = new Map(live.map(node => [node.id, node]));
    const actual = new Map(merged.map(node => [node.id, node]));
    assert.deepEqual([...actual.keys()].sort(), [...expected.keys()].sort());
    for (const [id, node] of expected) {
        assert.deepEqual(actual.get(id), node, id);
    }
});

test('API export writes per-tab files, global and manifest', async (t) => {
    const fixture = readJson(FIXTURE);
    const { server, url } = await startServer(fixture);
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'nodered-export-'));
    t.after(async () => { await closeServer(server); fs.rmSync(dir, { recursive: true, force: true }); });

    const result = await runCli(['export', '--from-api', '--base-url', url, '--dir', dir]);
    assert.equal(result.status, 0, result.output);
    const manifest = readJson(path.join(dir, 'manifest.json'));
    assert.equal(manifest.tabs.length, 2);
    assert.ok(fs.existsSync(path.join(dir, 'global.json')));
    const repo = loadRepo(dir);
    const merged = mergeRepo(repo, true);
    assert.deepEqual(
        merged.map(node => node.id).sort(),
        fixture.map(node => node.id).sort()
    );
});

test('no-op apply performs no PUT', async (t) => {
    const fixture = readJson(FIXTURE);
    const { server, state, url } = await startServer(fixture);
    const dir = await makeRepo(FIXTURE);
    t.after(async () => { await closeServer(server); fs.rmSync(dir, { recursive: true, force: true }); });

    const result = await runCli(['deploy', '--dir', dir, '--base-url', url, '--apply']);
    assert.equal(result.status, 0, result.output);
    assert.match(result.output, /No changes/);
    assert.equal(state.puts.length, 0);
});

test('dry-run reports a changed node without writing', async (t) => {
    const fixture = readJson(FIXTURE);
    const { server, state, url } = await startServer(fixture);
    const dir = await makeRepo(FIXTURE);
    editNode(dir, 'Tab A', 'a1', { payload: 'two' });
    t.after(async () => { await closeServer(server); fs.rmSync(dir, { recursive: true, force: true }); });

    const result = await runCli(['deploy', '--dir', dir, '--base-url', url, '--dry-run']);
    assert.equal(result.status, 0, result.output);
    assert.match(result.output, /change nodes a1/);
    assert.equal(state.puts.length, 0);
});

test('apply updates only the changed tab and writes a backup', async (t) => {
    const fixture = readJson(FIXTURE);
    const { server, state, url } = await startServer(fixture);
    const dir = await makeRepo(FIXTURE);
    editNode(dir, 'Tab A', 'a1', { payload: 'two' });
    t.after(async () => { await closeServer(server); fs.rmSync(dir, { recursive: true, force: true }); });

    const result = await runCli(['deploy', '--dir', dir, '--base-url', url, '--apply']);
    assert.equal(result.status, 0, result.output);
    assert.equal(state.puts.length, 1);
    assert.equal(state.puts[0].path, '/flow/tab-a');
    assert.equal(nodeValue(state.liveFlows, 'a1', 'payload'), 'two');
    const backups = fs.readdirSync(path.join(dir, 'backups'));
    assert.equal(backups.length, 1);
    const manifest = readJson(path.join(dir, 'manifest.json'));
    assert.ok(manifest.deployedAt);
});

test('drift blocks deploy unless accepted', async (t) => {
    const fixture = readJson(FIXTURE);
    const { server, state, url } = await startServer(fixture);
    const dir = await makeRepo(FIXTURE);
    state.liveFlows.find(n => n.id === 'a1').payload = 'remote';
    t.after(async () => { await closeServer(server); fs.rmSync(dir, { recursive: true, force: true }); });

    const blocked = await runCli(['deploy', '--dir', dir, '--base-url', url, '--dry-run']);
    assert.notEqual(blocked.status, 0);
    assert.match(blocked.output, /drift/);
    assert.equal(state.puts.length, 0);

    const accepted = await runCli(['deploy', '--dir', dir, '--base-url', url, '--dry-run', '--accept-remote']);
    assert.equal(accepted.status, 0, accepted.output);
});

test('rollback restores the backup', async (t) => {
    const fixture = readJson(FIXTURE);
    const { server, state, url } = await startServer(fixture);
    const dir = await makeRepo(FIXTURE);
    editNode(dir, 'Tab A', 'a1', { payload: 'two' });
    t.after(async () => { await closeServer(server); fs.rmSync(dir, { recursive: true, force: true }); });

    const deploy = await runCli(['deploy', '--dir', dir, '--base-url', url, '--apply']);
    assert.equal(deploy.status, 0, deploy.output);
    const backup = fs.readdirSync(path.join(dir, 'backups'))[0];
    const rollback = await runCli(['rollback', '--dir', dir, '--base-url', url, '--backup', path.join(dir, 'backups', backup)]);
    assert.equal(rollback.status, 0, rollback.output);
    assert.equal(nodeValue(state.liveFlows, 'a1', 'payload'), 'one');
});

test('global changes require include-global and allow-config-changes', async (t) => {
    const fixture = readJson(FIXTURE);
    const { server, state, url } = await startServer(fixture);
    const dir = await makeRepo(FIXTURE);
    const globalFile = path.join(dir, 'global.json');
    const globalFlow = readJson(globalFile);
    globalFlow.configs[0].options = '{"host":"changed"}';
    writeJson(globalFile, globalFlow);
    t.after(async () => { await closeServer(server); fs.rmSync(dir, { recursive: true, force: true }); });

    const skipped = await runCli(['deploy', '--dir', dir, '--base-url', url, '--dry-run']);
    assert.equal(skipped.status, 0, skipped.output);
    assert.match(skipped.output, /global changes detected/);

    const blocked = await runCli(['deploy', '--dir', dir, '--base-url', url, '--dry-run', '--include-global']);
    assert.notEqual(blocked.status, 0);
    assert.match(blocked.output, /require --allow-config-changes/);
    assert.equal(state.puts.length, 0);
});

test('tab config changes require allow-config-changes', async (t) => {
    const fixture = readJson(FIXTURE);
    const { server, state, url } = await startServer(fixture);
    const dir = await makeRepo(FIXTURE);
    const file = tabFile(dir, 'Tab A');
    const flow = readJson(file);
    flow.configs = [{ id: 'cfg-tab', type: 'redis-config', name: 'tab-cfg', options: '{}' }];
    writeJson(file, flow);
    t.after(async () => { await closeServer(server); fs.rmSync(dir, { recursive: true, force: true }); });

    const result = await runCli(['deploy', '--dir', dir, '--base-url', url, '--dry-run']);
    assert.notEqual(result.status, 0);
    assert.match(result.output, /require --allow-config-changes/);
    assert.equal(state.puts.length, 0);
});

test('unresolved placeholders fail before authentication', async (t) => {
    const dir = await makeRepo(PLACEHOLDER_FIXTURE);
    fs.rmSync(path.join(dir, 'secrets.local.json'));
    t.after(() => fs.rmSync(dir, { recursive: true, force: true }));

    const result = await runCli(['deploy', '--dir', dir, '--base-url', 'http://127.0.0.1:1', '--dry-run']);
    assert.notEqual(result.status, 0);
    assert.match(result.output, /unresolved placeholders/);
});

test('apply deploys global config changes when allowed', async (t) => {
    const fixture = readJson(FIXTURE);
    const { server, state, url } = await startServer(fixture);
    const dir = await makeRepo(FIXTURE);
    const globalFile = path.join(dir, 'global.json');
    const globalFlow = readJson(globalFile);
    globalFlow.configs[0].options = '{"host":"changed"}';
    writeJson(globalFile, globalFlow);
    t.after(async () => { await closeServer(server); fs.rmSync(dir, { recursive: true, force: true }); });

    const result = await runCli([
        'deploy', '--dir', dir, '--base-url', url, '--apply',
        '--include-global', '--allow-config-changes'
    ]);
    assert.equal(result.status, 0, result.output);
    assert.ok(state.puts.some(item => item.path === '/flow/global'));
    const config = state.liveFlows.find(node => node.id === 'cfg-1');
    assert.equal(config.options, '{"host":"changed"}');
});

test('extra live tabs are reported and -AllowDelete refuses', async (t) => {
    const fixture = readJson(FIXTURE);
    fixture.push({ id: 'tab-extra', type: 'tab', label: 'Extra' });
    const { server, state, url } = await startServer(fixture);
    const dir = await makeRepo(FIXTURE);
    t.after(async () => { await closeServer(server); fs.rmSync(dir, { recursive: true, force: true }); });

    const reported = await runCli(['deploy', '--dir', dir, '--base-url', url, '--dry-run']);
    assert.equal(reported.status, 0, reported.output);
    assert.match(reported.output, /live tabs not in repo/);
    assert.equal(state.puts.length, 0);

    const refused = await runCli(['deploy', '--dir', dir, '--base-url', url, '--dry-run', '--allow-delete']);
    assert.notEqual(refused.status, 0);
    assert.match(refused.output, /tab deletion is not implemented/);
    assert.equal(state.puts.length, 0);
});

test('failed apply rolls back already deployed tabs', async (t) => {
    const fixture = readJson(FIXTURE);
    const { server, state, url } = await startServer(fixture);
    const dir = await makeRepo(FIXTURE);
    editNode(dir, 'Tab A', 'a1', { payload: 'two' });
    editNode(dir, 'Tab B', 'b1', { name: 'b2' });
    state.failPutId = 'tab-b';
    state.failOnce = true;
    t.after(async () => { await closeServer(server); fs.rmSync(dir, { recursive: true, force: true }); });

    const result = await runCli(['deploy', '--dir', dir, '--base-url', url, '--apply']);
    assert.notEqual(result.status, 0);
    assert.match(result.output, /Rolling back/);
    assert.equal(nodeValue(state.liveFlows, 'a1', 'payload'), 'one');
});
