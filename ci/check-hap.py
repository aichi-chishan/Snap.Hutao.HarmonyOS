"""Fail closed on absent, corrupt or incorrectly targeted unsigned HAP output."""
from pathlib import Path
import hashlib,json,re,sys,zipfile
from bundled_text import verify_hap, PROJECT, RAW
from managed_assets import verify_images
hap=Path(sys.argv[1])
revision=sys.argv[2] if len(sys.argv)>2 else None
if not hap.is_file() or hap.stat().st_size == 0:
    raise SystemExit('Expected nonempty unsigned HAP is missing')
with zipfile.ZipFile(hap) as archive:
    bad=archive.testzip()
    if bad:raise SystemExit('HAP CRC failure: '+bad)
    if archive.namelist().count('module.json') != 1:
        raise SystemExit('Expected exactly one HAP manifest')
    manifest=json.loads(archive.read('module.json'))
    packed=verify_hap(archive) if '--packed' in sys.argv[3:] else None
    images=verify_images(archive, PROJECT/RAW, revision) if packed else None
    if images:
        print('Verified image library '+json.dumps(images),file=sys.stderr)
    if revision is not None:
        if archive.namelist().count('ets/modules.abc') != 1 or archive.getinfo('ets/modules.abc').file_size == 0:
            raise SystemExit('Missing, empty or duplicate compiled entry module')
        name='resources/rawfile/build-revision.txt'
        if not re.fullmatch('[0-9a-f]{40}',revision) or archive.namelist().count(name)!=1:
            raise SystemExit('Expected one build revision for the checked out commit')
        if archive.read(name)!=(revision+'\n').encode('ascii'):
            raise SystemExit('HAP source revision does not match the checked out commit')
app=manifest['app'];module=manifest['module']
if (app.get('minAPIVersion'),app.get('targetAPIVersion'),app.get('apiReleaseType')) != (260000026,260000026,'Release'):
    raise SystemExit('Unexpected packaged API compatibility')
if set(module.get('deviceTypes',[])) != {'phone','tablet','2in1'}:
    raise SystemExit('Unexpected packaged device types')
if revision is not None:
    app_source=Path(__file__).resolve().parents[1]/'AppScope'/'app.json5'
    expected=json.loads(app_source.read_text(encoding='utf-8-sig'))['app']
    for key in ('bundleName','versionName','versionCode'):
        if expected.get(key) is None or app.get(key)!=expected[key]:
            raise SystemExit('HAP does not match the checked out '+key)
    if module.get('name') != 'entry' or app.get('debug') is not True:
        raise SystemExit('Expected the entry debug HAP')
    for key, value in [('configColorModeChangePerformanceInArkUI', 'true'), ('ohos.arkui.UIMaterial.state', 'enable')]:
        packed_values = [item.get('value') for item in module.get('metadata', []) if item.get('name') == key]
        if packed_values != [value]:
            raise SystemExit('Unexpected or duplicate packed module metadata: '+key)
with hap.open('rb') as stream:sha=hashlib.file_digest(stream,'sha256').hexdigest()
if revision is not None:
    # CI saves stdout verbatim as hap.json. Keep the small human-facing receipt in the job log.
    print(f'Verified HAP revision={revision} bytes={hap.stat().st_size} sha256={sha} api=26 devices=phone,tablet,2in1 theme=optimized',
          file=sys.stderr)
print(json.dumps({'bytes':hap.stat().st_size,'sha256':sha,'sourceRevision':revision,'packedText':packed,'images':images,
                  'app':app,'module':module},indent=2))
