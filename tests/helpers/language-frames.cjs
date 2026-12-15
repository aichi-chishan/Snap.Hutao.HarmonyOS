// Build the same byte frames the isolated Linux runner packs, in memory only.
const { spawnSync } = require('node:child_process');
const path = require('node:path');
const assert = require('node:assert/strict');

function languageFrames(locale, includeBase = false) {
  const script = [
    'from ci.bundled_text import PROJECT, RAW, language_frames',
    'import sys, base64, json',
    'name = "metadata/locale_" + sys.argv[1] + ".json"',
    'sources = [name] + (["metadata/avatar_meta.json"] if sys.argv[2] == "1" else [])',
    'frames = (entry for path in sources for entry in language_frames(path, (PROJECT / RAW / path).read_bytes()))',
    'print(json.dumps({p:base64.b64encode(b).decode("ascii") for p,b,_ in frames}))'
  ].join('\n');
  const proc = spawnSync(process.platform === 'win32' ? 'python' : 'python3',
    ['-B', '-c', script, locale, includeBase ? '1' : '0'], {cwd: path.join(__dirname, '../..'), maxBuffer: 24 * 1024 * 1024});
  assert.equal(proc.status, 0, proc.error?.message ?? proc.stderr?.toString());
  const files = new Map(Object.entries(JSON.parse(proc.stdout.toString())).map(
    ([name, bytes]) => [name, Uint8Array.from(Buffer.from(bytes, 'base64'))]));
  const header = files.get('metadata/locale_' + locale + '.json.z');
  assert.equal(Buffer.from(header.slice(0, 4)).toString(), 'HTL1');
  return files;
}
module.exports = { languageFrames };
