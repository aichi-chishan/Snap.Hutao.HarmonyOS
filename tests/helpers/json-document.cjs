// Exercise the production document adapter with a deterministic picker file provider.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../../ci/node_modules/typescript');
const filename = path.resolve(__dirname, '../../entry/src/main/ets/data/local/JsonDocument.ets');
const compilation = ts.transpileModule(fs.readFileSync(filename, 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true,
});
assert.equal(compilation.diagnostics.length, 0);

module.exports = function loadJsonDocument(fileIo, allocations = [], encode = text => new TextEncoder().encode(text)) {
  const util = {
    TextDecoder: { create(encoding, options) {
      const decoder = new TextDecoder(encoding, options);
      return { decodeToString: (bytes, opts) => decoder.decode(bytes, opts) };
    } },
    TextEncoder: { create: () => ({ encodeInto: encode }) },
  };
  const exports = {};
  vm.runInNewContext(compilation.outputText, {
    exports, setTimeout,
    ArrayBuffer: class extends ArrayBuffer { constructor(size) { super(size); allocations.push(size); } },
    require: id => {
      if (id === '@kit.ArkTS') return { util };
      if (id === '@kit.CoreFileKit') return { fileIo };
      throw Error('Unexpected native dependency in JSON adapter ' + id);
    },
  }, { filename });
  return exports.JsonDocument;
};
