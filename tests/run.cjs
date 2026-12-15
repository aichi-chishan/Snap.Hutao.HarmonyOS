// Host regressions supplement, but do not replace, the official ArkTS compiler/device tests.
const { readdirSync } = require('node:fs');
const { resolve } = require('node:path');
const { spawnSync } = require('node:child_process');
const root = resolve(__dirname, '..');
const files = readdirSync(__dirname).filter(file => file !== 'run.cjs' && /\.(cjs|mjs)$/.test(file)).sort();
files.push('../scripts/test-challenge-regressions.cjs');
// Report independent failures together. A failed child still fails the entire job.
const failed = [];
for (const file of files) {
  // Each suite has its own Node process. A hung test must fail visibly and leave later suites runnable.
  const started=Date.now();
  console.log('Running ' + file);
  const result = spawnSync(process.execPath, [resolve(__dirname, file)], {
    cwd: root, env: process.env, stdio: 'inherit', timeout: 90000, killSignal: 'SIGKILL'
  });
  if (result.error) {
    failed.push(file);
    console.error(`FAILED: ${file} (${result.error.code || result.error.message} after ${Date.now()-started} ms)`);
    continue;
  }
  if (result.status !== 0) {
    failed.push(file);
    console.error(`FAILED: ${file} (${result.signal || 'exit ' + result.status})`);
  }
}
if (failed.length) {
  console.error(`FAIL: ${failed.length} of ${files.length} host regression suites: ${failed.join(', ')}`);
  process.exitCode = 1;
} else {
  console.log(`PASS: ${files.length} host regression suites`);
}
