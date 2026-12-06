#!/usr/bin/env node
/**
 * Node-RED asset management CLI.
 *
 * Commands:
 *   export   --from-file <flows.json> | --from-api --base-url <url>
 *   merge    --dir <node_red> [--out <file>]
 *   validate --dir <node_red> | --file <flows.json>
 *   deploy   --dir <node_red> --base-url <url> [--dry-run|--apply]
 *   rollback --dir <node_red> --base-url <url> --backup <dir>
 *
 * No npm dependencies: only Node built-ins.
 */
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const DEFAULT_ROOT = path.resolve(__dirname, '..');
const DEFAULT_BASE_URL = 'http://127.0.0.1:1880';
const PRODUCTION_TAB_ID = '478da32c6371f90c';
const PRODUCTION_TAB_LABEL = 'biliup 直传 v2';
const BOOLEAN_FLAGS = new Set([
    'from-api', 'dry-run', 'apply', 'include-global', 'allow-config-changes',
    'allow-delete', 'accept-remote', 'no-write-manifest', 'help', 'stdout'
]);
const PLACEHOLDER_RE = /__[A-Z0-9][A-Z0-9_]*__/g;
const SENSITIVE_VALUE_PATTERNS = [
    { name: 'wechat wxid', re: /wxid_[A-Za-z0-9]+/g },
    { name: 'serverchan url', re: /https:\/\/sctapi\.ftqq\.com\/[A-Za-z0-9]+\.send/g },
    { name: 'bearer token', re: /Bearer\s+(?!__)[A-Za-z0-9_!\-.]{8,}/g },
    { name: 'private ip', re: /\b(?:10\.\d{1,3}\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3})\b/g },
    { name: 'source path', re: /\/mnt\/record\/OBS\b/g }
];

function parseArgs(argv) {
    const args = { _: [] };
    for (let i = 0; i < argv.length; i++) {
        const token = argv[i];
        if (token.startsWith('--')) {
            const key = token.slice(2);
            if (BOOLEAN_FLAGS.has(key)) {
                args[key] = true;
            } else {
                const value = argv[i + 1];
                if (value === undefined || value.startsWith('--')) {
                    throw new Error(`missing value for --${key}`);
                }
                args[key] = value;
                i++;
            }
        } else {
            args._.push(token);
        }
    }
    return args;
}

function rootDirOf(args) {
    return path.resolve(args.dir || DEFAULT_ROOT);
}

function readJson(file) {
    const text = fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, '');
    return JSON.parse(text);
}

function writeJson(file, value) {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, JSON.stringify(value, null, 2) + '\n', 'utf8');
}

function readJsonIfExists(file, fallback) {
    return fs.existsSync(file) ? readJson(file) : fallback;
}

function sha256(text) {
    return crypto.createHash('sha256').update(text, 'utf8').digest('hex');
}

function canonicalize(value) {
    if (Array.isArray(value)) return value.map(canonicalize);
    if (value && typeof value === 'object') {
        const out = {};
        for (const key of Object.keys(value).sort()) out[key] = canonicalize(value[key]);
        return out;
    }
    return value;
}

function sortById(list) {
    if (!Array.isArray(list)) return list;
    return list.slice().sort((a, b) => String(a && a.id || '').localeCompare(String(b && b.id || '')));
}

function normalizeForHash(flow) {
    const clone = JSON.parse(JSON.stringify(flow));
    if (Array.isArray(clone.nodes)) clone.nodes = sortById(clone.nodes);
    if (Array.isArray(clone.configs)) clone.configs = sortById(clone.configs);
    if (Array.isArray(clone.subflows)) {
        clone.subflows = sortById(clone.subflows).map(sf => {
            const item = { ...sf };
            if (Array.isArray(item.nodes)) item.nodes = sortById(item.nodes);
            if (Array.isArray(item.configs)) item.configs = sortById(item.configs);
            return item;
        });
    }
    return clone;
}

function flowHash(flow) {
    return sha256(JSON.stringify(canonicalize(normalizeForHash(flow))));
}

function flowArrayHash(flows) {
    return sha256(JSON.stringify(canonicalize(sortById(flows))));
}

function slugify(value) {
    const text = String(value || 'tab').normalize('NFKC')
        .replace(/[^\p{L}\p{N}]+/gu, '-')
        .replace(/^-+|-+$/g, '')
        .toLowerCase();
    return text || 'tab';
}

function flowFileFor(rootDir, tab) {
    return path.join('flows', `${tab.id}-${slugify(tab.label)}.json`);
}

function loadSecrets(rootDir) {
    const file = path.join(rootDir, 'secrets.local.json');
    return readJsonIfExists(file, { version: 1, values: {} });
}

function loadDeployment(rootDir) {
    const file = path.join(rootDir, 'deployment.local.json');
    return readJsonIfExists(file, { version: 1, values: {} });
}

function buildRedactionState(existingSecrets, deploymentValues = {}) {
    const secrets = { ...(existingSecrets || {}) };
    const wxidMap = new Map();
    const bearerMap = new Map();
    for (const [key, value] of Object.entries(secrets)) {
        if (key.startsWith('__WECHAT_WXID_')) wxidMap.set(value, key);
        if (key.startsWith('__AUTH_TOKEN_')) bearerMap.set(value, key);
    }
    const deployment = Object.entries(deploymentValues)
        .filter(([, value]) => typeof value === 'string' && value)
        .sort((a, b) => b[1].length - a[1].length)
        .map(([placeholder, value]) => ({ placeholder, value }));
    return { secrets, wxidMap, bearerMap, deployment };
}

function redactString(value, state) {
    if (typeof value !== 'string' || !value) return value;

    let out = value;
    out = out.replace(/https:\/\/sctapi\.ftqq\.com\/[A-Za-z0-9]+\.send/g, (match) => {
        state.secrets.__SERVERCHAN_URL__ = match;
        return '__SERVERCHAN_URL__';
    });
    out = out.replace(/wxid_[A-Za-z0-9]+/g, (match) => {
        if (!state.wxidMap.has(match)) {
            const placeholder = `__WECHAT_WXID_${state.wxidMap.size + 1}__`;
            state.wxidMap.set(match, placeholder);
            state.secrets[placeholder] = match;
        }
        return state.wxidMap.get(match);
    });
    out = out.replace(/(Bearer\s+)([A-Za-z0-9_!\-.]{8,})/g, (match, prefix, token) => {
        if (token.startsWith('__')) return match;
        if (!state.bearerMap.has(token)) {
            const placeholder = `__AUTH_TOKEN_${state.bearerMap.size + 1}__`;
            state.bearerMap.set(token, placeholder);
            state.secrets[placeholder] = token;
        }
        return `${prefix}${state.bearerMap.get(token)}`;
    });
    for (const { placeholder, value } of state.deployment || []) {
        out = out.split(value).join(placeholder);
    }
    return out;
}

function redactValue(value, state) {
    if (typeof value === 'string') return redactString(value, state);
    if (Array.isArray(value)) return value.map(item => redactValue(item, state));
    if (value && typeof value === 'object') {
        const out = {};
        for (const [key, item] of Object.entries(value)) out[key] = redactValue(item, state);
        return out;
    }
    return value;
}

function overlayString(value, secrets, deployment = {}) {
    if (typeof value !== 'string' || !value) return value;
    let out = value;
    for (const mapping of [deployment, secrets]) {
        for (const [placeholder, actual] of Object.entries(mapping || {})) {
            if (typeof actual === 'string' && out.includes(placeholder)) {
                out = out.split(placeholder).join(actual);
            }
        }
    }
    return out;
}

function overlayValue(value, secrets, deployment = {}) {
    if (typeof value === 'string') return overlayString(value, secrets, deployment);
    if (Array.isArray(value)) return value.map(item => overlayValue(item, secrets, deployment));
    if (value && typeof value === 'object') {
        const out = {};
        for (const [key, item] of Object.entries(value)) out[key] = overlayValue(item, secrets, deployment);
        return out;
    }
    return value;
}

function findPlaceholders(value, found = new Set()) {
    if (typeof value === 'string') {
        const matches = value.match(PLACEHOLDER_RE);
        if (matches) matches.forEach(m => found.add(m));
    } else if (Array.isArray(value)) {
        value.forEach(item => findPlaceholders(item, found));
    } else if (value && typeof value === 'object') {
        Object.values(value).forEach(item => findPlaceholders(item, found));
    }
    return found;
}

function checkNoUnresolved(flow, label) {
    const unresolved = [...findPlaceholders(flow)];
    if (unresolved.length > 0) {
        throw new Error(`${label} still has unresolved placeholders: ${unresolved.join(', ')}. Fill node_red/secrets.local.json first.`);
    }
}

function sanitizeForBackup(value) {
    if (Array.isArray(value)) return value.map(sanitizeForBackup);
    if (value && typeof value === 'object') {
        const out = {};
        for (const [key, item] of Object.entries(value)) {
            if (key === 'credentials') continue;
            out[key] = sanitizeForBackup(item);
        }
        return out;
    }
    return value;
}

function scanSensitive(value, location = '', hits = []) {
    if (typeof value === 'string') {
        for (const pattern of SENSITIVE_VALUE_PATTERNS) {
            pattern.re.lastIndex = 0;
            if (pattern.re.test(value)) hits.push(`${location || '<root>'}: ${pattern.name}`);
        }
    } else if (Array.isArray(value)) {
        value.forEach((item, index) => scanSensitive(item, `${location}[${index}]`, hits));
    } else if (value && typeof value === 'object') {
        for (const [key, item] of Object.entries(value)) {
            if (/^(credentials|password|passwd|secret|token|cookie|cookies)$/i.test(key) && item) {
                hits.push(`${location}.${key}: sensitive key`);
            }
            scanSensitive(item, `${location}.${key}`, hits);
        }
    }
    return hits;
}

function mergeById(liveList, repoList) {
    const map = new Map();
    for (const item of liveList || []) map.set(item.id, item);
    for (const item of repoList || []) map.set(item.id, item);
    return [...map.values()];
}

function changedKeys(a, b) {
    const keys = new Set([...Object.keys(a || {}), ...Object.keys(b || {})]);
    const changed = [];
    for (const key of keys) {
        if (JSON.stringify(canonicalize(a ? a[key] : null)) !== JSON.stringify(canonicalize(b ? b[key] : null))) {
            changed.push(key);
        }
    }
    return changed;
}

function diffFlow(repoFlow, liveFlow) {
    const details = [];
    for (const key of ['label', 'info', 'disabled', 'env']) {
        const repoValue = JSON.stringify(canonicalize(repoFlow ? repoFlow[key] : null));
        const liveValue = JSON.stringify(canonicalize(liveFlow ? liveFlow[key] : null));
        if (repoValue !== liveValue) details.push(`field ${key}`);
    }
    for (const kind of ['nodes', 'configs', 'subflows']) {
        const repoMap = new Map((repoFlow && repoFlow[kind] || []).map(n => [n.id, n]));
        const liveMap = new Map((liveFlow && liveFlow[kind] || []).map(n => [n.id, n]));
        for (const id of new Set([...repoMap.keys(), ...liveMap.keys()])) {
            if (!repoMap.has(id)) details.push(`remove ${kind} ${id}`);
            else if (!liveMap.has(id)) details.push(`add ${kind} ${id}`);
            else if (JSON.stringify(canonicalize(repoMap.get(id))) !== JSON.stringify(canonicalize(liveMap.get(id)))) {
                details.push(`change ${kind} ${id} (${changedKeys(repoMap.get(id), liveMap.get(id)).join(',') || 'value'})`);
            }
        }
    }
    return details;
}

function configChanges(repoFlow, liveFlow) {
    const details = [];
    for (const kind of ['configs', 'subflows']) {
        const repoMap = new Map((repoFlow && repoFlow[kind] || []).map(n => [n.id, n]));
        const liveMap = new Map((liveFlow && liveFlow[kind] || []).map(n => [n.id, n]));
        for (const id of repoMap.keys()) {
            if (!liveMap.has(id)) details.push(`add ${kind} ${id}`);
            else if (JSON.stringify(canonicalize(repoMap.get(id))) !== JSON.stringify(canonicalize(liveMap.get(id)))) {
                details.push(`change ${kind} ${id}`);
            }
        }
    }
    return details;
}

function splitFlatFlows(flat) {
    if (!Array.isArray(flat)) throw new Error('flows file must contain a JSON array');
    const tabs = flat.filter(n => n && n.type === 'tab');
    const subflows = flat.filter(n => n && n.type === 'subflow');
    const tabIds = new Set(tabs.map(t => t.id));
    const subflowIds = new Set(subflows.map(s => s.id));
    const byTab = new Map();
    const bySubflow = new Map();
    const globalConfigs = [];
    for (const node of flat) {
        if (!node || node.type === 'tab' || node.type === 'subflow') continue;
        if (node.z) {
            if (tabIds.has(node.z)) {
                if (!byTab.has(node.z)) byTab.set(node.z, []);
                byTab.get(node.z).push(node);
            } else if (subflowIds.has(node.z)) {
                if (!bySubflow.has(node.z)) bySubflow.set(node.z, []);
                bySubflow.get(node.z).push(node);
            } else {
                throw new Error(`node ${node.id} has unknown z=${node.z}`);
            }
        } else {
            globalConfigs.push(node);
        }
    }
    const tabFlows = tabs.map(tab => {
        const out = { id: tab.id };
        for (const key of ['label', 'disabled', 'info', 'env']) {
            if (Object.prototype.hasOwnProperty.call(tab, key)) out[key] = tab[key];
        }
        out.nodes = byTab.get(tab.id) || [];
        return out;
    });
    const globalFlow = { id: 'global' };
    if (globalConfigs.length) globalFlow.configs = globalConfigs;
    if (subflows.length) {
        globalFlow.subflows = subflows.map(sf => {
            const out = { ...sf };
            out.nodes = bySubflow.get(sf.id) || [];
            return out;
        });
    }
    return { tabs, tabFlows, globalFlow };
}

function readPalette(rootDir) {
    const file = path.join(rootDir, 'package.json');
    if (!fs.existsSync(file)) return {};
    const pkg = readJson(file);
    return pkg.dependencies || {};
}

function writeExport(rootDir, options) {
    const { source, baseUrl, tabs, tabFlows, globalFlow, nodeRedVersion, dryRun } = options;
    const secretsFile = path.join(rootDir, 'secrets.local.json');
    const existingSecrets = loadSecrets(rootDir).values || {};
    const deployment = loadDeployment(rootDir);
    const deploymentValues = deployment.values || {};
    if (Object.keys(deploymentValues).length === 0) {
        console.warn('WARNING: deployment.local.json is missing or empty; private endpoints/paths may remain in exported assets');
    }
    const state = buildRedactionState(existingSecrets, deploymentValues);
    const redactedTabs = tabFlows.map(flow => redactValue(flow, state));
    const redactedGlobal = redactValue(globalFlow, state);
    const manifestTabs = [];
    const files = [];

    for (let i = 0; i < tabFlows.length; i++) {
        const actual = tabFlows[i];
        const redacted = redactedTabs[i];
        const file = flowFileFor(rootDir, actual);
        files.push(file);
        manifestTabs.push({
            id: actual.id,
            label: actual.label || '',
            file,
            repoHash: flowHash(redacted),
            liveHash: flowHash(actual)
        });
    }

    const totalNodes =
        tabFlows.length +
        tabFlows.reduce((sum, flow) => sum + (flow.nodes || []).length + (flow.configs || []).length, 0) +
        (globalFlow.configs || []).length +
        (globalFlow.subflows || []).reduce((sum, sf) => sum + 1 + (sf.nodes || []).length + (sf.configs || []).length, 0);
    const manifest = {
        version: 1,
        generatedAt: new Date().toISOString(),
        source,
        nodeRedVersion: nodeRedVersion || '4.1.2',
        palette: readPalette(rootDir),
        tabs: manifestTabs,
        global: {
            file: 'global.json',
            repoHash: flowHash(redactedGlobal),
            liveHash: flowHash(globalFlow)
        },
        counts: {
            tabs: tabFlows.length,
            nodes: totalNodes
        }
    };

    if (dryRun) {
        console.log(`DryRun export: ${tabFlows.length} tabs, ${manifest.counts.nodes} nodes`);
        for (const file of [...files, 'global.json', 'manifest.json']) console.log(`  would write ${file}`);
        console.log(`  would update secrets.local.json with ${Object.keys(state.secrets).length} values`);
        return manifest;
    }

    for (let i = 0; i < tabFlows.length; i++) writeJson(path.join(rootDir, files[i]), redactedTabs[i]);
    writeJson(path.join(rootDir, 'global.json'), redactedGlobal);
    writeJson(secretsFile, { version: 1, values: state.secrets });
    writeJson(path.join(rootDir, 'manifest.json'), manifest);
    console.log(`Exported ${tabFlows.length} tabs, ${manifest.counts.nodes} nodes from ${source}`);
    console.log(`Redacted values written to ${path.relative(rootDir, secretsFile)} (gitignored)`);
    return manifest;
}

async function authenticate(baseUrl) {
    const username = process.env.NODE_RED_USERNAME;
    const password = process.env.NODE_RED_PASSWORD;
    if (!username || !password) {
        throw new Error('NODE_RED_USERNAME/NODE_RED_PASSWORD are not set; use Export/Deploy PowerShell wrapper or set them for this process');
    }
    const body = new URLSearchParams({
        client_id: 'node-red-admin',
        grant_type: 'password',
        username,
        password,
        // Node-RED's password exchange does not default an omitted scope to
        // the user permissions; without an explicit scope the token is issued
        // with an undefined scope and every Admin API call returns 401.
        scope: '*'
    });
    const response = await fetch(`${baseUrl.replace(/\/+$/, '')}/auth/token`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body
    });
    if (!response.ok) throw new Error(`authentication failed: HTTP ${response.status}`);
    const data = await response.json();
    if (!data.access_token) throw new Error('authentication failed: no access_token');
    return data.access_token;
}

async function apiRequest(baseUrl, token, method, apiPath, body) {
    const url = `${baseUrl.replace(/\/+$/, '')}${apiPath}`;
    const headers = { Authorization: `Bearer ${token}` };
    if (method === 'GET' && apiPath === '/flows') headers['Node-RED-API-Version'] = 'v2';
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    const response = await fetch(url, {
        method,
        headers,
        body: body === undefined ? undefined : JSON.stringify(body)
    });
    if (!response.ok) {
        let detail = '';
        try { detail = (await response.text()).slice(0, 500); } catch { /* ignore */ }
        throw new Error(`${method} ${apiPath} failed: HTTP ${response.status}${detail ? ` - ${detail}` : ''}`);
    }
    if (response.status === 204) return null;
    const contentType = response.headers.get('content-type') || '';
    return contentType.includes('application/json') ? response.json() : response.text();
}

async function getFlows(baseUrl, token) {
    return apiRequest(baseUrl, token, 'GET', '/flows');
}

async function getFlow(baseUrl, token, id) {
    return apiRequest(baseUrl, token, 'GET', `/flow/${encodeURIComponent(id)}`);
}

async function getGlobal(baseUrl, token) {
    return apiRequest(baseUrl, token, 'GET', '/flow/global');
}

async function putFlow(baseUrl, token, id, flow) {
    return apiRequest(baseUrl, token, 'PUT', `/flow/${encodeURIComponent(id)}`, flow);
}

async function putGlobal(baseUrl, token, globalFlow) {
    return apiRequest(baseUrl, token, 'PUT', '/flow/global', globalFlow);
}

async function deleteFlow(baseUrl, token, id) {
    return apiRequest(baseUrl, token, 'DELETE', `/flow/${encodeURIComponent(id)}`);
}

function loadRepo(rootDir) {
    const manifestFile = path.join(rootDir, 'manifest.json');
    if (!fs.existsSync(manifestFile)) throw new Error(`manifest not found: ${manifestFile}; run Export first`);
    const manifest = readJson(manifestFile);
    const secrets = loadSecrets(rootDir).values || {};
    const deployment = loadDeployment(rootDir).values || {};
    const tabEntries = manifest.tabs.map(tab => {
        const file = path.join(rootDir, tab.file);
        const redacted = readJson(file);
        const deployed = overlayValue(redacted, secrets, deployment);
        return { manifest: tab, file, redacted, deployed };
    });
    const globalFile = path.join(rootDir, manifest.global.file || 'global.json');
    const redactedGlobal = readJson(globalFile);
    const deployedGlobal = overlayValue(redactedGlobal, secrets, deployment);
    return { manifest, secrets, deployment, tabEntries, globalFile, redactedGlobal, deployedGlobal };
}

function mergeRepo(repo, useDeployed = true) {
    const flows = [];
    for (const entry of repo.tabEntries) {
        const flow = useDeployed ? entry.deployed : entry.redacted;
        const tabNode = { type: 'tab', id: flow.id };
        for (const key of ['label', 'disabled', 'info', 'env']) {
            if (Object.prototype.hasOwnProperty.call(flow, key)) tabNode[key] = flow[key];
        }
        flows.push(tabNode, ...(flow.nodes || []), ...(flow.configs || []));
    }
    const globalFlow = useDeployed ? repo.deployedGlobal : repo.redactedGlobal;
    flows.push(...(globalFlow.configs || []));
    for (const subflow of globalFlow.subflows || []) {
        const { nodes, configs, ...definition } = subflow;
        flows.push(definition, ...(nodes || []), ...(configs || []));
    }
    return flows;
}

function validateFlows(flows, options = {}) {
    const problems = [];
    if (!Array.isArray(flows)) throw new Error('flows must be an array');
    const ids = new Map();
    const scopes = new Set();
    for (const node of flows) {
        if (!node || typeof node !== 'object') {
            problems.push('node is not an object');
            continue;
        }
        if (!node.id) problems.push('node without id');
        else if (ids.has(node.id)) problems.push(`duplicate id ${node.id}`);
        else ids.set(node.id, node);
        if (node.type === 'tab' || node.type === 'subflow') scopes.add(node.id);
    }
    for (const node of flows) {
        if (!node || !node.id) continue;
        if (node.z && !scopes.has(node.z)) problems.push(`node ${node.id} has unknown z=${node.z}`);
        for (const port of node.wires || []) {
            for (const target of port || []) {
                if (target && !ids.has(target)) problems.push(`node ${node.id} wires to missing ${target}`);
            }
        }
        if (node.type === 'function' && typeof node.func === 'string') {
            try {
                new Function('msg', 'node', 'context', 'flow', 'global', 'env', 'RED',
                    `return (async () => {\n${node.func}\n})();`);
            } catch (error) {
                problems.push(`function ${node.id} syntax: ${error.message}`);
            }
        }
    }
    const tabs = flows.filter(n => n && n.type === 'tab');
    if (tabs.length === 0) problems.push('no tab nodes');
    if (options.expectedTabs) {
        const actualIds = new Set(tabs.map(t => t.id));
        for (const expected of options.expectedTabs) {
            if (!actualIds.has(expected.id)) problems.push(`missing expected tab ${expected.id} (${expected.label || ''})`);
        }
    }
    if (options.productionTab) {
        const production = tabs.find(t => t.id === options.productionTab.id);
        if (!production) problems.push(`missing production tab ${options.productionTab.id}`);
        else if (options.productionTab.label && production.label !== options.productionTab.label) {
            problems.push(`production tab label is "${production.label}", expected "${options.productionTab.label}"`);
        }
    }
    if (options.redactedFlows) {
        const sensitive = [];
        scanSensitive(options.redactedFlows, '', sensitive);
        if (sensitive.length) problems.push(`sensitive values in redacted assets: ${sensitive.join('; ')}`);
    }
    return { problems, tabs: tabs.length, nodes: flows.length };
}

function validateRepo(rootDir, options = {}) {
    const repo = loadRepo(rootDir);
    const deployed = mergeRepo(repo, true);
    const redacted = mergeRepo(repo, false);
    const result = validateFlows(deployed, {
        expectedTabs: repo.manifest.tabs,
        productionTab: { id: PRODUCTION_TAB_ID, label: PRODUCTION_TAB_LABEL },
        redactedFlows: redacted
    });
    const unresolved = [...findPlaceholders(repo.deployedGlobal)];
    for (const entry of repo.tabEntries) unresolved.push(...findPlaceholders(entry.deployed));
    const warnings = unresolved.length
        ? [`unresolved placeholders (fill node_red/secrets.local.json before deploy): ${[...new Set(unresolved)].join(', ')}`]
        : [];
    return { ...result, repo, warnings };
}

function buildTabBody(repoFlow, liveFlow) {
    const body = { id: repoFlow.id, label: repoFlow.label !== undefined ? repoFlow.label : liveFlow.label };
    for (const key of ['disabled', 'info', 'env']) {
        if (Object.prototype.hasOwnProperty.call(repoFlow, key)) body[key] = repoFlow[key];
    }
    body.nodes = repoFlow.nodes || [];
    const configs = mergeById(liveFlow.configs || [], repoFlow.configs || []);
    if (configs.length) body.configs = configs;
    return body;
}

function buildGlobalBody(repoGlobal, liveGlobal) {
    const body = { id: 'global' };
    const configs = mergeById(liveGlobal.configs || [], repoGlobal.configs || []);
    const subflows = mergeById(liveGlobal.subflows || [], repoGlobal.subflows || []);
    if (configs.length) body.configs = configs;
    if (subflows.length) body.subflows = subflows;
    return body;
}

function assertConfigsPreserved(before, after) {
    const afterIds = new Set((after || []).map(n => n.id));
    const missing = (before || []).filter(n => !afterIds.has(n.id)).map(n => n.id);
    if (missing.length) throw new Error(`config nodes disappeared after deploy: ${missing.join(', ')}`);
}

function formatDiff(title, details) {
    if (!details.length) return `${title}: no changes`;
    return `${title}:\n${details.map(d => `  - ${d}`).join('\n')}`;
}

async function cmdExport(args) {
    const rootDir = rootDirOf(args);
    if (args['from-file']) {
        const flat = readJson(path.resolve(args['from-file']));
        const { tabs, tabFlows, globalFlow } = splitFlatFlows(flat);
        writeExport(rootDir, {
            source: 'file',
            tabs,
            tabFlows,
            globalFlow,
            nodeRedVersion: args['node-red-version'],
            dryRun: !!args['dry-run']
        });
        return;
    }
    if (!args['from-api']) throw new Error('export requires --from-file <flows.json> or --from-api');
    const baseUrl = args['base-url'] || DEFAULT_BASE_URL;
    const token = await authenticate(baseUrl);
    const all = await getFlows(baseUrl, token);
    const tabs = (all.flows || []).filter(n => n.type === 'tab');
    const tabFlows = [];
    for (const tab of tabs) tabFlows.push(await getFlow(baseUrl, token, tab.id));
    const globalFlow = await getGlobal(baseUrl, token);
    writeExport(rootDir, {
        source: 'api',
        baseUrl,
        tabs,
        tabFlows,
        globalFlow,
        nodeRedVersion: args['node-red-version'],
        dryRun: !!args['dry-run']
    });
}

function cmdMerge(args) {
    const rootDir = rootDirOf(args);
    const repo = loadRepo(rootDir);
    const flows = mergeRepo(repo, true);
    const out = path.resolve(args.out || path.join(rootDir, 'build', 'flows.json'));
    if (!args['dry-run']) writeJson(out, flows);
    console.log(`Merged ${repo.tabEntries.length} tabs, ${flows.length} nodes -> ${out}`);
}

function cmdValidate(args) {
    const rootDir = rootDirOf(args);
    let flows;
    let result;
    if (args.file) {
        flows = readJson(path.resolve(args.file));
        result = validateFlows(flows, {
            productionTab: { id: PRODUCTION_TAB_ID, label: PRODUCTION_TAB_LABEL },
            redactedFlows: flows
        });
    } else {
        result = validateRepo(rootDir);
        flows = mergeRepo(result.repo, true);
    }
    console.log(`Validated ${result.tabs} tabs, ${result.nodes} nodes`);
    for (const warning of result.warnings || []) console.warn(`WARNING: ${warning}`);
    if (result.problems.length) {
        for (const problem of result.problems) console.error(`ERROR: ${problem}`);
        process.exitCode = 1;
        return;
    }
    console.log('Validation passed');
}

async function cmdDeploy(args) {
    const rootDir = rootDirOf(args);
    const baseUrl = args['base-url'] || DEFAULT_BASE_URL;
    const apply = !!args.apply;
    const dryRun = !apply;
    const repo = loadRepo(rootDir);
    for (const entry of repo.tabEntries) checkNoUnresolved(entry.deployed, entry.manifest.file);
    checkNoUnresolved(repo.deployedGlobal, repo.manifest.global.file || 'global.json');

    const token = await authenticate(baseUrl);
    const all = await getFlows(baseUrl, token);
    const liveTabs = (all.flows || []).filter(n => n.type === 'tab');
    const liveTabIds = new Set(liveTabs.map(t => t.id));
    const manifestIds = new Set(repo.manifest.tabs.map(t => t.id));

    const drift = [];
    for (const entry of repo.manifest.tabs) {
        if (!liveTabIds.has(entry.id)) {
            drift.push(`missing live tab ${entry.id} (${entry.label || ''})`);
            continue;
        }
        const live = await getFlow(baseUrl, token, entry.id);
        if (flowHash(live) !== entry.liveHash) drift.push(`drift in tab ${entry.id} (${entry.label || ''})`);
    }
    const liveGlobal = await getGlobal(baseUrl, token);
    if (flowHash(liveGlobal) !== repo.manifest.global.liveHash) drift.push('drift in global config/subflows');
    if (drift.length && !args['accept-remote']) {
        throw new Error(`NAS drift detected; run Export or pass --accept-remote:\n${drift.map(d => `  - ${d}`).join('\n')}`);
    }
    if (drift.length && args['accept-remote']) {
        console.warn('WARNING: accepting remote drift');
        drift.forEach(d => console.warn(`  - ${d}`));
    }

    const liveById = new Map();
    const plans = [];
    for (const entry of repo.tabEntries) {
        if (!liveTabIds.has(entry.manifest.id)) {
            throw new Error(`live tab ${entry.manifest.id} not found; cannot update`);
        }
        const live = await getFlow(baseUrl, token, entry.manifest.id);
        liveById.set(entry.manifest.id, live);
        const body = buildTabBody(entry.deployed, live);
        const configDiffs = configChanges(entry.deployed, live);
        if (configDiffs.length && !args['allow-config-changes']) {
            throw new Error(`config changes in ${entry.manifest.id} require --allow-config-changes:\n${configDiffs.map(d => `  - ${d}`).join('\n')}`);
        }
        const details = diffFlow(body, live);
        if (details.length) plans.push({ kind: 'tab', id: entry.manifest.id, label: entry.manifest.label, body, details, configDiffs });
    }

    const globalBody = buildGlobalBody(repo.deployedGlobal, liveGlobal);
    const globalConfigDiffs = configChanges(repo.deployedGlobal, liveGlobal);
    const globalDetails = diffFlow(globalBody, liveGlobal);
    let globalPlan = null;
    if (globalDetails.length) {
        if (!args['include-global']) {
            console.warn(`WARNING: global changes detected but --include-global not set; skipping:\n${globalDetails.map(d => `  - ${d}`).join('\n')}`);
        } else if (globalConfigDiffs.length && !args['allow-config-changes']) {
            throw new Error(`global config/subflow changes require --allow-config-changes:\n${globalConfigDiffs.map(d => `  - ${d}`).join('\n')}`);
        } else {
            globalPlan = { kind: 'global', body: globalBody, details: globalDetails, configDiffs: globalConfigDiffs };
        }
    }

    const extraTabs = liveTabs.filter(t => !manifestIds.has(t.id));
    if (extraTabs.length) {
        if (!args['allow-delete']) {
            console.warn(`WARNING: live tabs not in repo (not deleted): ${extraTabs.map(t => `${t.id} ${t.label || ''}`).join(', ')}`);
        } else {
            throw new Error(`tab deletion is not implemented in this change; remove manually: ${extraTabs.map(t => `${t.id} ${t.label || ''}`).join(', ')}`);
        }
    }

    console.log(formatDiff('tabs', plans.flatMap(p => p.details.map(d => `${p.label || p.id}: ${d}`))));
    if (globalPlan) console.log(formatDiff('global', globalPlan.details));

    if (!plans.length && !globalPlan) {
        console.log('No changes to deploy');
        return;
    }
    if (dryRun) {
        console.log('DryRun: no live writes performed');
        return;
    }

    const timestamp = new Date().toISOString().replace(/[:.]/g, '-');
    const backupDir = path.resolve(args['backup-dir'] || path.join(rootDir, 'backups', timestamp));
    fs.mkdirSync(backupDir, { recursive: true });
    writeJson(path.join(backupDir, 'live-global.json'), sanitizeForBackup(liveGlobal));
    for (const [id, flow] of liveById) writeJson(path.join(backupDir, `live-${id}.json`), sanitizeForBackup(flow));
    writeJson(path.join(backupDir, 'plan.json'), {
        createdAt: new Date().toISOString(),
        baseUrl,
        tabs: plans.map(p => ({ id: p.id, label: p.label, details: p.details })),
        global: globalPlan ? globalPlan.details : []
    });
    console.log(`Backup written to ${backupDir}`);

    let globalApplied = false;
    const appliedTabs = [];
    try {
        if (globalPlan) {
            await putGlobal(baseUrl, token, globalPlan.body);
            globalApplied = true;
            const currentGlobal = await getGlobal(baseUrl, token);
            assertConfigsPreserved(liveGlobal.configs || [], currentGlobal.configs || []);
            const liveSubflowIds = new Set((liveGlobal.subflows || []).map(s => s.id));
            const currentSubflowIds = new Set((currentGlobal.subflows || []).map(s => s.id));
            const missing = [...liveSubflowIds].filter(id => !currentSubflowIds.has(id));
            if (missing.length) throw new Error(`subflows disappeared after global deploy: ${missing.join(', ')}`);
            console.log('Deployed global config/subflows');
        }
        for (const plan of plans) {
            await putFlow(baseUrl, token, plan.id, plan.body);
            appliedTabs.push(plan.id);
            const current = await getFlow(baseUrl, token, plan.id);
            assertConfigsPreserved(liveById.get(plan.id).configs || [], current.configs || []);
            console.log(`Deployed tab ${plan.label || plan.id}`);
        }
    } catch (error) {
        console.error(`Deploy failed: ${error.message}`);
        console.error('Rolling back...');
        try {
            if (globalApplied) await putGlobal(baseUrl, token, liveGlobal);
            for (const id of appliedTabs) await putFlow(baseUrl, token, id, liveById.get(id));
            console.error('Rollback completed');
        } catch (rollbackError) {
            console.error(`Rollback failed: ${rollbackError.message}`);
            console.error(`Backup is at ${backupDir}; restore manually with rollback command`);
        }
        throw error;
    }

    if (!args['no-write-manifest']) {
        for (const entry of repo.manifest.tabs) {
            const current = await getFlow(baseUrl, token, entry.id);
            entry.liveHash = flowHash(current);
        }
        repo.manifest.global.liveHash = flowHash(await getGlobal(baseUrl, token));
        repo.manifest.deployedAt = new Date().toISOString();
        writeJson(path.join(rootDir, 'manifest.json'), repo.manifest);
        console.log('Updated manifest live hashes');
    }
    console.log('Deploy completed');
}

async function cmdRollback(args) {
    if (!args.backup) throw new Error('rollback requires --backup <dir>');
    const backupDir = path.resolve(args.backup);
    const baseUrl = args['base-url'] || DEFAULT_BASE_URL;
    const token = await authenticate(baseUrl);
    const globalFile = path.join(backupDir, 'live-global.json');
    if (fs.existsSync(globalFile)) {
        await putGlobal(baseUrl, token, readJson(globalFile));
        console.log('Restored global config/subflows');
    }
    const files = fs.readdirSync(backupDir).filter(name => /^live-.+\.json$/.test(name) && name !== 'live-global.json');
    for (const file of files) {
        const flow = readJson(path.join(backupDir, file));
        if (!flow.id) throw new Error(`backup file ${file} has no id`);
        await putFlow(baseUrl, token, flow.id, flow);
        console.log(`Restored tab ${flow.id}`);
    }
    console.log('Rollback completed');
}

function usage() {
    console.log(`Usage: node node_red/scripts/node-red-cli.mjs <command> [options]

Commands:
  export   --from-file <flows.json> | --from-api --base-url <url> [--dry-run]
  merge    [--dir <node_red>] [--out <flows.json>] [--dry-run]
  validate [--dir <node_red>] [--file <flows.json>]
  deploy   [--dir <node_red>] --base-url <url> [--dry-run|--apply]
           [--include-global] [--allow-config-changes] [--allow-delete]
           [--accept-remote] [--backup-dir <dir>]
  rollback [--dir <node_red>] --base-url <url> --backup <dir>

Credentials: NODE_RED_USERNAME / NODE_RED_PASSWORD (set by PowerShell wrappers).
`);
}

async function main() {
    const args = parseArgs(process.argv.slice(2));
    if (args.help || !args._[0]) { usage(); return; }
    const command = args._[0];
    switch (command) {
        case 'export': await cmdExport(args); break;
        case 'merge': cmdMerge(args); break;
        case 'validate': cmdValidate(args); break;
        case 'deploy': await cmdDeploy(args); break;
        case 'rollback': await cmdRollback(args); break;
        default:
            usage();
            throw new Error(`unknown command: ${command}`);
    }
}

export {
    splitFlatFlows,
    flowHash,
    flowArrayHash,
    redactValue,
    overlayValue,
    buildRedactionState,
    findPlaceholders,
    scanSensitive,
    sanitizeForBackup,
    loadRepo,
    mergeRepo,
    validateFlows,
    validateRepo,
    buildTabBody,
    buildGlobalBody,
    diffFlow,
    configChanges,
    mergeById,
    canonicalize
};

if (process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url))) {
    main().catch(error => {
        console.error(`ERROR: ${error.message}`);
        process.exitCode = 1;
    });
}
