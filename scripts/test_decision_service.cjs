// node scripts/test_decision_service.cjs <path/to/typescript.js>
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.argv[2] || 'typescript');
const states = [];
let legacyLoaded = false;
let resolveRun;
let failLoad = false;
let threadConfig = {};
let loadedThreads;
let maxThreads = 16;
let loadedLayaThreads;
const native = {
  h2oLoadAsync: async (_path, threads) => { loadedThreads = threads; if (failLoad) throw new Error('load failed'); return JSON.stringify({cpu_threads:Math.min(threads,6)}); },
  h2oReleaseAsync: async () => {},
  h2oDecideAsync: () => new Promise(resolve => { resolveRun = resolve; }),
};
const legacy = {
  loadLaya: async (_filesDir, threads) => { legacyLoaded = true; loadedLayaThreads = threads; },
  releaseLaya: async () => { legacyLoaded = false; },
  isLayaReady: () => true,
  isLayaLoaded: () => legacyLoaded,
  decideLaya: async () => { legacyLoaded = false; throw new Error('legacy failure'); },
};
const executionContext={exports:{}};
vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(__dirname,'../entry/src/main/ets/services/ModelExecutionService.ets'),'utf8'),
 {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText,executionContext);
const execution=executionContext.exports;
const layaConfig = {exports: {}};
vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/models/LayaModelConfig.ets'), 'utf8'),
  {compilerOptions: {module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020}}).outputText, layaConfig);
const context = {exports:{}, require: name => {
  if (name.includes('ModelExecutionService')) return execution;
  if (name.includes('NativeInferenceService')) return {
    NativeInferenceService: class {
      async cancelTitleGeneration() {}
      modelThreadInfo() { return { maxThreads }; }
    }
  };
  if (name === 'libentry.so') return {default:native};
  if (name === '@ohos.file.fs') return {default:{statSync:()=>({isFile:()=>true}),readText:async()=>JSON.stringify(threadConfig)}};
  if (name.includes('LayaDecisionService')) return legacy;
  if (name.includes('LayaModelConfig')) return layaConfig.exports;
  if (name.includes('RerankerService')) return {isRerankerActive:()=>false};
  if (name.includes('ModelDirectoryPreflightService')) return {
    ModelDirectoryPreflightService:class {async requireCompatible(){}}
  };
  return {};
}};
const source = fs.readFileSync(path.join(__dirname,'../entry/src/main/ets/services/DecisionService.ets'),'utf8');
vm.runInNewContext(ts.transpileModule(source, {compilerOptions:{module:ts.ModuleKind.CommonJS,
  target:ts.ScriptTarget.ES2020}}).outputText,context);
const service = context.exports;
const h2o = {id:'h2o',configPath:'/h2o/config.json'};
(async () => {
  service.observeDecisionRuntime(state => states.push(state));
  const releaseChat = execution.ModelExecutionService.acquire('chat');
  await assert.rejects(service.loadDecision('/files',h2o), /当前模型任务/);
  assert.equal(service.isDecisionLoaded(),false);
  releaseChat();
  assert.equal(await service.loadDecision('/files',h2o),4);
  assert.equal(service.loadedDecisionModel().id,'h2o');
  assert.equal(loadedThreads,4);
  const pending = service.decide('/files','record','choice','question',['a','b'],['a','b'],['a','b']);
  await assert.rejects(service.releaseDecision());
  await assert.rejects(service.loadDecision('/files',h2o));
  await assert.rejects(service.decide('/files','record','choice','question',[],[],[]));
  resolveRun('result');
  assert.equal(await pending,'result');
  assert.equal(states.at(-1),'loaded');
  await service.releaseDecision();
  await service.releaseDecision();
  assert.equal(service.isDecisionLoaded(),false);
  threadConfig = {thread_num: 8};
  await service.loadDecision('/files', h2o);
  assert.equal(loadedThreads, 8);
  await service.releaseDecision();
  maxThreads = 6;
  threadConfig = {thread_num: 17};
  assert.equal(await service.loadDecision('/files', h2o), 6);
  assert.equal(loadedThreads, 6);
  await service.releaseDecision();
  maxThreads = 16;
  for (const invalid of [0, 4.5, '8']) {
    threadConfig = {thread_num: invalid};
    await assert.rejects(service.loadDecision('/files', h2o), /thread_num/);
    assert.equal(service.isDecisionLoaded(), false);
    assert.equal(states.at(-1), 'idle');
  }
  threadConfig = {thread_num: 8};
  await service.loadDecision('/files', h2o, 2);
  assert.equal(loadedThreads, 2);
  await service.releaseDecision();
  await service.loadDecision('/files', h2o, 12);
  assert.equal(loadedThreads, 12);
  await service.releaseDecision();
  threadConfig = {};
  failLoad = true;
  await assert.rejects(service.loadDecision('/files',h2o));
  assert.equal(service.isDecisionLoaded(),false);
  assert.equal(states.at(-1),'idle');
  maxThreads = 2;
  await service.loadDecision('/files',{id: layaConfig.exports.LAYA_MODEL_ID});
  assert.equal(loadedLayaThreads, 2);
  await assert.rejects(service.decide('/files','record','choice','question',['a','b'],['a','b'],['a','b']));
  assert.equal(service.isDecisionLoaded(),false);
  assert.equal(states.at(-1),'idle');
  const imported = {id: 'renamed-directory', configPath: '/files/decision-models/imported/laya.mnn'};
  assert.equal(layaConfig.exports.layaModelRoot('/files', imported), '/files/decision-models/imported');
  await service.loadDecision('/files', imported);
  assert.equal(service.loadedDecisionModel().id, imported.id);
  await service.releaseDecision();
  console.log('PASS H2O and Laya lifecycle, busy guards, failed loads and legacy failure cleanup');
})().catch(error => {console.error(error);process.exitCode=1;});
