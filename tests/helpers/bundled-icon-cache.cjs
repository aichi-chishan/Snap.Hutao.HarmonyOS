// Execute the production cache in a fresh process-like scope with the caller's file/resource doubles.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const loadMediaState = require('./media-cache-state.cjs');
const ts = require(process.env.TYPESCRIPT_PATH || '../../ci/node_modules/typescript');
const source = fs.readFileSync(path.resolve(__dirname, '../../entry/src/main/ets/data/local/BundledIconCache.ets'), 'utf8');
assert.doesNotMatch(source, /fileIo\.\w+Sync\(/);
const compiled = ts.transpileModule(source, { reportDiagnostics: true,
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } });
assert.equal(compiled.diagnostics.length, 0);
module.exports = mocks => {
  const exports = {};
  vm.runInNewContext(compiled.outputText, {
    exports,
    require(id) {
      if (id === './MediaCacheState') {
        return mocks[id] ?? mocks.MediaCacheState ?? loadMediaState();
      }
      if (id.endsWith('/AppContext')) {
        const provider = mocks.AppContext.AppContextProvider;
        return { AppContextProvider: { ...provider, getResourceManager: () => {
          const manager=provider.getResourceManager();
          return { ...manager, async getRawFileContent(name) {
            if(name!=='bundled-icons.sha256')return manager.getRawFileContent(name);
            if(mocks.readIconSet)return mocks.readIconSet();
            throw Error('unstaged project');
          }};
        } } };
      }
      const dependency = mocks[id] ?? mocks[path.basename(id)];
      assert.ok(dependency, 'missing cache dependency ' + id);
      return dependency;
    },
  });
  return exports;
};
