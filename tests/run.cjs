// Host regressions supplement, but do not replace, the official ArkTS compiler/device tests.
const { readdirSync } = require('node:fs');
const { resolve } = require('node:path');
const { spawnSync } = require('node:child_process');
const root = resolve(__dirname, '..');
const files = readdirSync(__dirname).filter(file => file !== 'run.cjs' && /\.(cjs|mjs)$/.test(file)).sort();
files.push('../scripts/test-challenge-regressions.cjs');
// Report independent failures together. A failed child still fails the entire job.
const failed = [];

// Some host tests import other in-memory modules via data URLs. Printing nested URLs in
// error stacks can overwhelm a runner even after the failing test process has exited.
function report(stream, log) {
  if (!log) return;
  const lines = log.replace(/data:text\/javascript;base64,[A-Za-z0-9+/=]+/g, '[in-memory module]').split('\n');
  const limited = lines.map(line => line.length > 2048 ? line.slice(0, 1800) + ' … ' + line.slice(-200) : line).join('\n');
  const max = 96 * 1024;
  stream.write(limited.length > max ? limited.slice(0, max / 2) + '\n[output shortened]\n' + limited.slice(-max / 2) : limited);
}

for (const file of files) {
  // Each suite has its own Node process. A hung test must fail visibly and leave later suites runnable.
  const started = Date.now();
  console.log('Running ' + file);
  const result = spawnSync(process.execPath, [resolve(__dirname, file)], {
    cwd: root, env: process.env, encoding: 'utf8', maxBuffer: 16 * 1024 * 1024,
    stdio: ['ignore', 'pipe', 'pipe'], timeout: 90000, killSignal: 'SIGKILL'
  });
  report(process.stdout, result.stdout);
  report(process.stderr, result.stderr);
  if (result.error) {
    failed.push(file);
    console.error(`FAILED: ${file} (${result.error.code || result.error.message} after ${Date.now() - started} ms)`);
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
