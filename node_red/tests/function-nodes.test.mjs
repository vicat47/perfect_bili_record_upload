import test from 'node:test';
import assert from 'node:assert/strict';
import { findFunction, productionFlow, runFunction } from './flow-test-utils.mjs';

const ENV = {
    SOURCE_DIR: '/source',
    BILIUP_BIN: '/source/biliup',
    COOKIES: '/source/cookies.json',
    WECHAT_TARGET: 'wxid_test'
};

test('task parser builds a normal upload command', async () => {
    const flow = productionFlow();
    const node = findFunction(flow, '解析任务并生成命令');
    const { result } = await runFunction(node, {
        payload: { filename: 'video.mp4', bvid: 'BV1abc' }
    }, { env: ENV });
    assert.equal(result.length, 2);
    assert.match(result[0].payload, /-c '/);
    assert.match(result[0].payload, /video\.mp4/);
    assert.match(result[0].payload, /_split_/);
    assert.deepEqual(JSON.parse(result[1].payload), { filename: 'video.mp4', bvid: 'BV1abc' });
});

test('task parser handles split segment input', async () => {
    const flow = productionFlow();
    const node = findFunction(flow, '解析任务并生成命令');
    const { result } = await runFunction(node, {
        payload: { filename: 'video_split_2.mp4', bvid: 'BV1abc' }
    }, { env: ENV });
    assert.match(result[0].payload, /video_split_2\.mp4/);
    assert.doesNotMatch(result[0].payload, /while \[/);
});

test('task parser rejects unsafe or incomplete tasks', async () => {
    const flow = productionFlow();
    const node = findFunction(flow, '解析任务并生成命令');
    const cases = [
        { filename: '../evil.mp4', bvid: 'BV1abc' },
        { filename: 'video.avi', bvid: 'BV1abc' },
        { filename: 'video.mp4', bvid: 'not-a-bvid' },
        { filename: 'video.mp4' },
        { bvid: 'BV1abc' }
    ];
    for (const payload of cases) {
        await assert.rejects(
            runFunction(node, { payload }, { env: ENV }),
            undefined,
            JSON.stringify(payload)
        );
    }
});

test('upload result handles success, failure and profile loss', async () => {
    const flow = productionFlow();
    const node = findFunction(flow, '处理上传结果');
    const task = { filename: 'video.mp4', bvid: 'BV1abc', profile: '123456' };
    const taskJson = JSON.stringify({ filename: task.filename, bvid: task.bvid });

    const success = await runFunction(node, { payload: { code: 0 } }, {
        env: ENV,
        flow: { directTask: task, directTaskJson: taskJson, directErr: '', directLog: 'ok' }
    });
    assert.equal(success.result.length, 3);
    assert.equal(success.result[0].payload.target, 'wxid_test');
    assert.match(success.result[0].payload.content, /直传完成/);
    assert.equal(success.result[1].topic, 'biliup:processing:uploading');
    assert.equal(success.result[2], null);

    const failure = await runFunction(node, { payload: { code: 1 } }, {
        env: ENV,
        flow: { directTask: task, directTaskJson: taskJson, directErr: 'boom', directLog: '' }
    });
    assert.match(failure.result[0].payload.content, /直传失败/);
    assert.equal(failure.result[1].topic, 'biliup:processing:uploading');
    assert.equal(failure.result[2].payload, taskJson);
    assert.doesNotMatch(failure.result[2].payload, /profile/);
});

test('exception handler reports failure and preserves task JSON', async () => {
    const flow = productionFlow();
    const node = findFunction(flow, '处理异常');
    const taskJson = JSON.stringify({ filename: 'video.mp4', bvid: 'BV1abc' });
    const result = await runFunction(node, { error: new Error('boom') }, {
        env: ENV,
        flow: { directTask: { filename: 'video.mp4' }, directTaskJson: taskJson }
    });
    assert.equal(result.result.length, 3);
    assert.match(result.result[0].payload.content, /异常/);
    assert.match(result.result[0].payload.content, /boom/);
    assert.equal(result.result[1].topic, 'biliup:processing:uploading');
    assert.equal(result.result[2].payload, taskJson);
});

test('progress parser extracts process, size and queue data', async () => {
    const flow = productionFlow();
    const node = findFunction(flow, '解析进度');
    const sample = [
        'PID=123',
        'FILE=/source/video.mp4',
        'pos:\t500',
        'SIZE=1000',
        'QUEUE=2',
        'FAILED=1',
        'PROC={"filename":"video.mp4","bvid":"BV1abc"}',
        'wchar: 500',
        '---io---',
        'rchar: 1000',
        'QUEUEJSON=["{\\"filename\\":\\"a.mp4\\"}"]',
        'FAILEDJSON=["{\\"filename\\":\\"b.mp4\\"}"]'
    ].join('\n');
    const { result } = await runFunction(node, { payload: sample }, { flow: {} });
    assert.equal(result.payload.active, true);
    assert.equal(result.payload.pid, '123');
    assert.equal(result.payload.filename, 'video.mp4');
    assert.equal(result.payload.bvid, 'BV1abc');
    assert.equal(result.payload.bytes, 500);
    assert.equal(result.payload.size, 1000);
    assert.equal(result.payload.percent, 50);
    assert.equal(result.payload.queue, 2);
    assert.equal(result.payload.failed, 1);
    assert.equal(result.payload.queueItems.length, 1);
    assert.equal(result.payload.failedItems.length, 1);
    assert.match(result.headers['Content-Type'], /application\/json/);
});
