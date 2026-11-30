// node scripts/test_thinking_mode.cjs <path/to/typescript.js>
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.argv[2] || 'typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
function compile(source) { return ts.transpileModule(source, { compilerOptions: {
  module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
} }).outputText; }
function moduleFrom(file, require) {
  const module = { exports: {} };
  vm.runInNewContext(compile(fs.readFileSync(path.join(root,file),'utf8')), {module,exports:module.exports,require});
  return module.exports;
}
const { modelThinkingSupport } = moduleFrom('utils/modelThinking.ets', () => {});
const contextWindow = moduleFrom('utils/chatContext.ets', () => ({}));
const template = "{% if enable_thinking is defined and enable_thinking is false %}{{ '<think>\\n\\n</think>' }}{% endif %}";
const llm = JSON.stringify({ jinja: { chat_template: template } });
assert.equal(modelThinkingSupport('{}',llm).supported, true);
assert.equal(modelThinkingSupport('{}',llm).defaultEnabled, true);
assert.equal(modelThinkingSupport('{"jinja":{"context":{"enable_thinking":false}}}',llm).defaultEnabled,false);
assert.equal(modelThinkingSupport('{"use_template":false}',llm).supported,false);
assert.equal(modelThinkingSupport('{}','{"jinja":{"chat_template":"{% if add_generation_prompt %}answer{% endif %}"}}').supported,false);
assert.equal(modelThinkingSupport('{}','{"tags":["Think"]}').supported,false);
assert.equal(modelThinkingSupport(JSON.stringify({jinja: {chat_template: template}}),
  '{"jinja":{"chat_template":"fixed output"}}').supported, false,
  'llm_config template overrides config.json as in the native MNN merge');
assert.equal(modelThinkingSupport('{"jinja":{"context":{"enable_thinking":false}}}',
  JSON.stringify({jinja: {chat_template: template, context: {enable_thinking: true}}})).defaultEnabled, true);
assert.equal(modelThinkingSupport('{}','{"jinja":{"chat_template":"enable_thinking in documentation"}}').supported,false);
// Hunyuan and SmolLM3 use these forms in their published MNN templates.
const hunyuan = "{% if enable_thinking is defined and not enable_thinking %}</think>{% endif %}";
assert.equal(modelThinkingSupport('{}', JSON.stringify({jinja: {chat_template: hunyuan}})).supported, true);
const smol = "{%- if enable_thinking is not defined -%}\n{%- set enable_thinking = true -%}\n{%- endif -%}\n{%- if enable_thinking -%}<think>{%- endif -%}";
assert.equal(modelThinkingSupport('{}', JSON.stringify({jinja: {chat_template: smol}})).supported, true);
assert.equal(modelThinkingSupport('{}', JSON.stringify({jinja: {chat_template: smol}})).defaultEnabled, true);
const defaultOff = smol.replace('= true', '= false');
assert.equal(modelThinkingSupport('{}', JSON.stringify({jinja: {chat_template: defaultOff}})).defaultEnabled, false);
assert.equal(modelThinkingSupport('{"jinja":{"context":{"enable_thinking":false}}}', JSON.stringify({jinja: {chat_template: smol}})).defaultEnabled, false);
assert.equal(modelThinkingSupport('{"use_template":false}', JSON.stringify({jinja: {chat_template: smol}})).supported, false);
assert.equal(modelThinkingSupport('{}', JSON.stringify({jinja: {chat_template: '{% set enable_thinking = true %}{% if enable_thinking %}text{% endif %}'}})).supported, false);
assert.equal(modelThinkingSupport('{}', JSON.stringify({jinja: {chat_template: smol.split('{%- if enable_thinking -%}')[0] + 'fixed output'}})).supported, false,
  'a default assignment without a generation branch must not expose a switch');
assert.throws(() => modelThinkingSupport('{}','bad json'));
// Ark rejects unescaped literal braces that V8 accepts in legacy RegExp mode.
const thinkingSource = fs.readFileSync(path.join(root, 'utils/modelThinking.ets'), 'utf8');
const thinkingAst = ts.createSourceFile('modelThinking.ts', thinkingSource, ts.ScriptTarget.Latest, true);
function checkRegExpSyntax(node) {
  if (node.kind === ts.SyntaxKind.RegularExpressionLiteral) {
    const literal = node.getText(thinkingAst);
    assert.doesNotThrow(() => new RegExp(literal.slice(1, literal.lastIndexOf('/')), 'u'));
  }
  ts.forEachChild(node, checkRegExpSyntax);
}
checkRegExpSyntax(thinkingAst);
const qwen35 = JSON.stringify({jinja: {chat_template:
  "{%- if enable_thinking is defined and enable_thinking is true %}<think>{%- else %}<think>\\n\\n</think>{%- endif %}"}});
assert.equal(modelThinkingSupport('{"jinja":{"context":{"enable_thinking":true}}}', qwen35).supported, true);
assert.equal(modelThinkingSupport('{"jinja":{"context":{"enable_thinking":true}}}', qwen35).defaultEnabled, true);
assert.equal(modelThinkingSupport('{"jinja":{"context":{"enable_thinking":false}}}', qwen35).supported, true);
assert.equal(modelThinkingSupport('{"jinja":{"context":{"enable_thinking":false}}}', qwen35).defaultEnabled, false);
console.log('PASS strict RegExp syntax and Qwen3.5 explicit thinking defaults');
console.log('PASS thinking controls follow actual template branches and model defaults, not catalog tags');
const source = fs.readFileSync(path.join(root,'state/ChatViewModel.ets'),'utf8');
const ast = ts.createSourceFile('view.ts',source,ts.ScriptTarget.Latest,true);
const declaration = ast.statements.find(node => ts.isClassDeclaration(node) && node.name.text==='ChatViewModel');
const names=['settingFeedback','loadThinkingSettings','refreshThinkingMode','setThinkingEnabled','resetThinkingMode','saveThinkingSettings','currentGenerationSettings','contextWindowTokens','contextWindowStatus'];
const members=declaration.members.filter(node=>node.name && (names.includes(node.name.getText(ast)) || node.name.getText(ast).startsWith('thinking')));
let read = async name => name.endsWith('llm_config.json') ? llm : '{}';
let stat = async () => ({});
const store = new Map();
const Subject = vm.runInNewContext(compile(`class Subject { ${members.map(node=>node.getText(ast)).join('\n')} }`)+'\nSubject', {
  fs:{readText:name=>read(name),stat:name=>stat(name)},modelThinkingSupport,...contextWindow,
  preferences:{getPreferences:async()=>({get:async(key,fallback)=>store.get(key)??fallback,put:async(key,value)=>store.set(key,value),flush:async()=>{}})}
});
Object.assign(Subject.prototype, {
  currentModel() { return { id: this.selectedModelId, directoryName: this.selectedModelId }; },
  refreshModelUsage() {}
});
const flush=async()=>{for(let i=0;i<20;i++) await Promise.resolve();};
(async()=>{
  const view=new Subject();Object.assign(view,{context:{},selectedModelId:'model-a',modelPath:'/a/config.json',notify:()=>{},toastCallback:message=>{assert.equal(message, '下次生成使用此思考设置');}});
  await view.loadThinkingSettings();await flush();assert.equal(view.thinkingSupported,true);assert.equal(view.thinkingEnabled,true);
  assert.equal(view.contextWindowStatus,'default');
  assert.equal(view.contextWindowTokens,8192);
  assert.equal(view.currentGenerationSettings().thinkingEnabled,undefined,'untouched settings preserve the native model default');
  view.setThinkingEnabled(false);await flush();assert.equal(view.currentGenerationSettings().thinkingEnabled,false);
  assert.equal(JSON.parse(store.get('models'))['model-a'],false);
  view.selectedModelId='model-b';view.modelPath='/b/config.json';view.refreshThinkingMode();await flush();
  assert.equal(view.thinkingEnabled,true);assert.equal(view.currentGenerationSettings().thinkingEnabled,undefined);
  view.setThinkingEnabled(true);await flush();view.selectedModelId='model-a';view.modelPath='/a/config.json';view.refreshThinkingMode();await flush();assert.equal(view.thinkingEnabled,false);
  const reloaded=new Subject();Object.assign(reloaded,{context:{},selectedModelId:'model-a',modelPath:'/a/config.json',notify:()=>{}});
  reloaded.loadThinkingSettings();await flush();assert.equal(reloaded.thinkingEnabled,false);
  reloaded.resetThinkingMode();await flush();assert.equal(reloaded.thinkingEnabled,true);assert.equal(reloaded.currentGenerationSettings().thinkingEnabled,undefined);assert(!Object.hasOwn(JSON.parse(store.get('models')),'model-a'));
  view.busy=true;view.setThinkingEnabled(true);assert.equal(view.thinkingEnabled,false);view.busy=false;
  console.log('PASS per-model persistence, restart, restore defaults, busy guard and request settings');
  const waits=new Map();read=name=>new Promise(resolve=>waits.set(name,resolve));
  view.modelPath='/slow/config.json';view.refreshThinkingMode();view.modelPath='/new/config.json';view.refreshThinkingMode();
  assert.equal(view.contextWindowTokens, 0);
  assert.equal(view.contextWindowStatus, 'reading');
  waits.get('/new/config.json')('{"llm_config":"metadata.json","text_config":{"context_length":6144}}');
  await flush();
  waits.get('/new/metadata.json')(JSON.stringify({ ...JSON.parse(llm), text_config: { max_position_embeddings: 4096 } }));
  await flush();
  assert.equal(view.thinkingSupported,true);
  assert.equal(view.contextWindowTokens,4096);
  assert.equal(view.contextWindowStatus,'declared');
  waits.get('/slow/config.json')('{"max_position_embeddings":2048}');await flush();
  waits.get('/slow/llm_config.json')('{}');await flush();
  assert.equal(view.thinkingSupported,true,'stale reads cannot hide the current switch');
  assert.equal(view.contextWindowTokens,4096,'stale reads cannot replace the selected model context window');
  read=async()=>{throw Error('missing config');};view.refreshThinkingMode();await flush();assert.equal(view.thinkingSupported,false);assert.equal(view.currentGenerationSettings().thinkingEnabled,undefined);
  assert.equal(view.contextWindowTokens,0);
  assert.equal(view.contextWindowStatus,'unavailable');
  read=async()=>'{invalid json';view.refreshThinkingMode();await flush();
  assert.equal(view.contextWindowTokens,0);
  assert.equal(view.contextWindowStatus,'unavailable');
  view.filesDir='/models';view.modelPath='/models/model-a/config.json';
  view.builtinModelInstallService={getDownloadSpec:()=>({id:'model-a'})};
  read=async()=>{throw Error('missing config');};
  view.refreshThinkingMode();await flush();
  assert.equal(view.contextWindowStatus,'unavailable','a managed model with an existing directory needs a configuration check');
  stat=async()=>{throw {code:13900002};};
  view.refreshThinkingMode();await flush();
  assert.equal(view.contextWindowStatus,'notInstalled');
  assert.equal(view.contextWindowTokens,0);
  view.modelPath='/custom/config.json';view.refreshThinkingMode();await flush();
  assert.equal(view.contextWindowStatus,'unavailable','a missing custom path should point to the configuration');
  read=async name=>name.endsWith('llm_config.json')?'{}':'{"context_length":8192}';
  view.refreshThinkingMode();await flush();
  assert.equal(view.contextWindowTokens,8192);
  assert.equal(view.contextWindowStatus,'declared','an explicit 8192 differs from the default of the same size');
  console.log('PASS context window distinguishes reading, unreadable configuration, default and declared limits');
  const received=[];
  const native={generateChatStream:async(_turns,_limit,settings,_chunk,title)=>{received.push({settings,title});return {};},generateImageChatStream:async(_turns,_images,_limit,settings)=>{received.push({settings});return {};}};
  const {NativeInferenceService}=moduleFrom('services/NativeInferenceService.ets',id=>{
    if(id==='./ModelExecutionService') return moduleFrom('services/ModelExecutionService.ets',()=>({}));
    assert.equal(id,'libentry.so');return {default:native};
  });
  const bridge=new NativeInferenceService();await bridge.generateText([],128,{thinkingEnabled:false},()=>{});await bridge.generateImage([],{pixels:new ArrayBuffer(3),width:1,height:1},128,{thinkingEnabled:true},()=>{});await bridge.generateTitle([]);
  assert.equal(received[0].settings.thinkingEnabled,false);assert.equal(received[1].settings.thinkingEnabled,true);assert.equal(received[2].title,true);
  assert.equal(received[2].settings.thinkingEnabled,undefined,'native title scope independently disables thinking');
  console.log('PASS native bridge forwards text and image choices without changing title requests');
})().catch(error=>{console.error(error);process.exitCode=1;});
