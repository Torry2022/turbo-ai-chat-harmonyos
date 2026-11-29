const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.argv[2] || 'typescript');

const stores = new Map();
function getStore(name) {
  if (!stores.has(name)) stores.set(name, new Map());
  const data = stores.get(name);
  return {
    get: async (key, fallback) => data.get(key) ?? fallback,
    getAll: async () => Object.fromEntries(data),
    put: async (key, value) => data.set(key, value),
    flush: async () => {},
    getSync: (key, fallback) => data.get(key) ?? fallback,
    putSync: (key, value) => data.set(key, value),
    flushSync: () => {}
  };
}

function loadService(name) {
  const filename = path.join(__dirname, '..', 'entry/src/main/ets/services', name + '.ets');
  const source = ts.transpileModule(fs.readFileSync(filename, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const exports = {};
  vm.runInNewContext(source, {
    exports,
    require(name) {
      if (name === '@ohos.data.preferences') {
        return { default: { getPreferences: async (_, name) => getStore(name),
          getPreferencesSync: (_, options) => getStore(options.name) } };
      }
      if (name === '../utils/clientTtft') return { CLIENT_TTFT_METHOD: 'client_model_text_v1' };
      if (name === '@ohos.hidebug') return { default: { getSystemMemInfo: () => ({ availableMem: 4096n }) } };
      if (name === '@kit.BasicServicesKit') return { deviceInfo: { productModel: 'Test', displayVersion: 'v1' } };
      return { RuntimeStatsService: class {} };
    }
  });
  return exports;
}

(async () => {
  const { LocalModelBenchmark, compareTrialMetric } = loadService('LocalModelBenchmark');
  const history = new LocalModelBenchmark();
  const context = {};
  const sample = { inputTokens: 32, outputTokens: 64, firstOutputMs: 200, prefillMs: 150, decodeMs: 1000 };
  const old = { completedAt: 1, threads: 4, peakRssBytes: 1000, runs: [sample, sample, sample] };
  await getStore('local_model_benchmark_v1').put('qwen', JSON.stringify(old));
  await getStore('local_model_benchmark_v1').put('broken', '{');
  await history.save(context, { id: 'run_2', modelId: 'qwen', modelName: 'Qwen', revision: 'pinned',
    result: { ...old, completedAt: 2, threads: 6 } });
  await history.save(context, { id: 'run_3', modelId: 'qwen', modelName: 'Qwen', revision: 'pinned',
    result: { ...old, completedAt: 3, threads: 8 } });
  await history.save(context, { id: 'run_4', modelId: 'minicpm', result: { ...old, completedAt: 4 } });
  const records = await new LocalModelBenchmark().history(context);
  assert.equal(Array.from(records, (record) => record.id).join(','), 'run_4,run_3,run_2,legacy:qwen');
  assert.equal((await history.read(context, 'qwen')).threads, 8);
  assert.equal(records[3].revision, undefined);

  const testRecord = (modelId, revision, wait, decode, tokens = 64) => ({
    modelId, revision, result: { runs: [0, 1, 2].map(index => ({
      ...sample, firstOutputMs: wait + index, decodeMs: decode + index, outputTokens: tokens
    })) }
  });
  const faster = testRecord('qwen', 'pinned', 200, 500);
  const slower = testRecord('qwen', 'pinned', 224, 900);
  assert.equal(compareTrialMetric(faster, slower, 'firstOutput').leading, 1);
  const updated = { ...slower, result: { ...slower.result, ttftMethod: 'client_model_text_v1' } };
  assert.equal(compareTrialMetric(faster, updated, 'firstOutput').leading, 0);
  assert.equal(compareTrialMetric(slower, faster, 'rate').leading, 2);
  const overlap = compareTrialMetric(faster, testRecord('qwen', 'pinned', 201, 501), 'firstOutput');
  assert.equal(overlap.leading, 1);
  assert.equal(overlap.difference, 1);
  assert.equal(overlap.separated, false);
  assert.equal(compareTrialMetric(faster, testRecord('other', 'pinned', 224, 900), 'rate').leading, 0);
  assert.equal(compareTrialMetric(faster, testRecord('qwen', undefined, 224, 900), 'rate').leading, 0);
  const shorterRun = testRecord('qwen', 'pinned', 224, 900, 40);
  assert.equal(compareTrialMetric(faster, shorterRun, 'decode').leading, 0);
  assert.equal(compareTrialMetric(faster, shorterRun, 'rate').leading, 0);
  assert.equal(compareTrialMetric(faster, slower, 'decode').separated, true);
  assert.equal(compareTrialMetric(faster, shorterRun, 'prefill').leading, 0);
  slower.result.runs.forEach(run => { run.prefillMs = 180; });
  assert.equal(compareTrialMetric(faster, slower, 'prefill').difference, 30);
  faster.result.peakRssBytes = 1024 * 1048576;
  slower.result.peakRssBytes = 2048 * 1048576;
  assert.equal(compareTrialMetric(faster, slower, 'memory').first, 1024);
  assert.equal(compareTrialMetric(faster, slower, 'memory').leading, 0);

  const { ModelLoadDiagnostics, modelLoadDiagnosticText } = loadService('ModelLoadDiagnostics');
  const model = { id: 'qwen', name: 'Qwen' };
  const diag = new ModelLoadDiagnostics();
  assert.equal(diag.restore(context), undefined);
  diag.begin(model, 'chat', '2.2.0', 'pinned');
  diag.markStage('runtime');
  diag.finish();
  const restarted = new ModelLoadDiagnostics();
  assert.equal(restarted.restore(context), undefined, 'a completed load is not reported as interrupted');

  restarted.begin(model, 'chat', '2.2.0', 'pinned');
  restarted.markStage('checking');
  const failure = restarted.finish('读不到 /data/app/private/model；/storage/PrivatePath；file://HiddenPath；https://example.test/private?key=value');
  assert.equal(failure.outcome, 'failed');
  assert.equal(failure.availableMemoryBytes, 4 * 1024 * 1024);
  assert.match(modelLoadDiagnosticText(failure), /检查模型文件/);
  assert.doesNotMatch(modelLoadDiagnosticText(failure), /private\/model|PrivatePath|HiddenPath|example\.test|key=value/);
  const restoredFailure = new ModelLoadDiagnostics().restore(context);
  assert.equal(restoredFailure.outcome, 'failed');
  assert.equal(restoredFailure.modelId, model.id);
  assert.equal(restoredFailure.stage, 'checking');

  restarted.begin(model, 'chat', '2.2.0', 'pinned');
  restarted.markStage('runtime');
  const afterExit = new ModelLoadDiagnostics();
  const interrupted = afterExit.restore(context);
  assert.equal(interrupted.outcome, 'interrupted');
  assert.equal(interrupted.stage, 'runtime');
  assert.match(modelLoadDiagnosticText(interrupted), /加载中断，原因未记录/);
  assert.equal(new ModelLoadDiagnostics().restore(context).outcome, 'interrupted');
  afterExit.begin(model, 'chat', '2.2.0', 'pinned');
  afterExit.finish();
  assert.equal(new ModelLoadDiagnostics().restore(context), undefined);
  console.log('Model trial history and load diagnostics passed.');
})().catch(error => { console.error(error); process.exitCode = 1; });
