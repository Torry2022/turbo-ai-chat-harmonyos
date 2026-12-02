const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.argv[2] || 'typescript');

function loadClass(name, globals) {
  const file = path.join(__dirname, '../entry/src/main/ets/services', name + '.ets');
  const ast = ts.createSourceFile(name, fs.readFileSync(file, 'utf8'), ts.ScriptTarget.Latest, true);
  const source = ast.statements.find(ts.isClassDeclaration).getText(ast).replace('export class', 'class');
  const js = ts.transpileModule(source, {compilerOptions: {target: ts.ScriptTarget.ES2020}}).outputText;
  return vm.runInNewContext(js + '\n' + name, globals);
}

(async () => {
  const reads = [];
  const sizes = { 'laya.mnn': 644944912, 'laya.tokbin': 13257378 };
  const files = {
    listFile: async () => Object.keys(sizes),
    stat: async file => ({isDirectory: () => false, isFile: () => true, size: sizes[path.basename(file)], mtime: 0}),
    readText: async file => { reads.push(file); return '{}'; },
    access: async () => true
  };
  const Identity = loadClass('ModelIdentityService', {fs: files});
  const identity = new Identity();
  identity.digest = async () => 'digest';
  const laya = await identity.read('/models/renamed/laya.mnn');
  assert.deepEqual(reads, []);
  assert.equal(laya.configurationSha256, undefined);
  assert.equal(laya.fileManifestSha256, 'digest');
  assert.equal((await identity.read('/models/chat/config.json')).configurationSha256, 'digest');
  assert.deepEqual(reads, ['/models/chat/config.json', '/models/chat/llm_config.json']);

  files.listFile = async () => ['model.mnn.weight'];
  sizes['model.mnn.weight'] = 133;
  files.readText = async () => 'version https://git-lfs.github.com/spec/v1\noid sha256:test\nsize 51490816\n';
  const Preflight = loadClass('ModelDirectoryPreflightService', {fs: files, MODEL_PREFLIGHT_FILE_MISSING: 'file_missing'});
  const result = await new Preflight().validate('/models/embedding/config.json', false, [], false, true);
  assert.equal(result.compatible, false);
  assert.match(result.message, /model\.mnn\.weight.*Git LFS/);
  console.log('PASS binary model identity and incomplete Git LFS checkout');
})().catch(error => { console.error(error); process.exitCode = 1; });
