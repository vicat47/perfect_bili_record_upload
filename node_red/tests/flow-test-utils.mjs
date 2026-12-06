import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const testsDir = path.dirname(fileURLToPath(import.meta.url));
export const nodeRedDir = path.resolve(testsDir, '..');
export const repoRoot = path.resolve(nodeRedDir, '..');
export const fixturesDir = path.join(testsDir, 'fixtures');

export function readJson(file) {
    return JSON.parse(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''));
}

export function productionFlow() {
    const file = fs.readdirSync(path.join(nodeRedDir, 'flows'))
        .find(name => name.startsWith('478da32c6371f90c-'));
    if (!file) throw new Error('production flow file not found');
    return readJson(path.join(nodeRedDir, 'flows', file));
}

export function findFunction(flow, name) {
    const node = (flow.nodes || []).find(item => item.type === 'function' && item.name === name);
    if (!node) throw new Error(`function node not found: ${name}`);
    return node;
}

export function compileFunction(node) {
    return new Function(
        'msg', 'node', 'context', 'flow', 'global', 'env', 'RED',
        `return (async () => {\n${node.func}\n})();`
    );
}

export function makeFlowContext(initial = {}) {
    const values = new Map(Object.entries(initial));
    return {
        get(key) { return values.get(key); },
        set(key, value) { values.set(key, value); },
        keys() { return [...values.keys()]; },
        values
    };
}

export function makeEnv(initial = {}) {
    return {
        get(key) { return initial[key]; }
    };
}

export function makeNodeMock() {
    const messages = [];
    return {
        messages,
        error(message) { messages.push(String(message)); },
        warn(message) { messages.push(String(message)); },
        log(message) { messages.push(String(message)); },
        send() {},
        status() {}
    };
}

export async function runFunction(node, msg, options = {}) {
    const flow = makeFlowContext(options.flow || {});
    const env = makeEnv(options.env || {});
    const nodeMock = makeNodeMock();
    const result = await compileFunction(node)(
        msg,
        nodeMock,
        {},
        flow,
        {},
        env,
        {}
    );
    return { result, flow, env, node: nodeMock };
}
