// Create a fresh process-wide cache generation. Pass the same exports to every producer in a test.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../../ci/node_modules/typescript');
const file = path.resolve(__dirname, '../../entry/src/main/ets/data/local/MediaCacheState.ets');
const compiled = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
  reportDiagnostics: true, compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
});
assert.equal(compiled.diagnostics.length, 0);

module.exports = () => {
  const exports = {};
  vm.runInNewContext(compiled.outputText, { exports });
  return exports;
};
