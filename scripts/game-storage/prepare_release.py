"""Export only referenced Unity assets and portraits from an unpacked KNH release.

No network access, credentials, database copies, source mutation, or hosting cleanup.
The output manifest records HTTP metadata as well as checksums of uploaded bytes.
"""
import argparse
import gzip
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import shutil
from urllib.parse import urlsplit

MIME = {'.js': 'application/javascript', '.wasm': 'application/wasm',
        '.data': 'application/octet-stream', '.png': 'image/png', '.jpg': 'image/jpeg',
        '.jpeg': 'image/jpeg', '.webp': 'image/webp', '.json': 'application/json',
        '.mp3': 'audio/mpeg', '.ogg': 'audio/ogg', '.wav': 'audio/wav',
        '.woff': 'font/woff', '.woff2': 'font/woff2', '.ttf': 'font/ttf',
        '.bundle': 'application/octet-stream', '.bin': 'application/octet-stream'}
KEYS = ('loader', 'data', 'framework', 'wasm')


def safe_file(root, relative):
    if not isinstance(relative, str) or not relative or '\\' in relative:
        raise ValueError('Expected a relative POSIX asset path')
    path = PurePosixPath(relative)
    if path.is_absolute() or '..' in path.parts or ':' in relative or '?' in relative or '#' in relative:
        raise ValueError('Unsafe asset path: ' + relative)
    candidate = root.joinpath(*path.parts)
    if candidate.is_symlink() or not candidate.resolve().is_relative_to(root.resolve()):
        raise ValueError('Asset escapes release directory')
    if not candidate.is_file():
        raise ValueError('Missing asset: ' + relative)
    return candidate


def prepare(release, output, release_id, encoding='gzip', base_url=None):
    release, output = Path(release).resolve(), Path(output).resolve()
    if not re.fullmatch(r'[a-z0-9][a-z0-9._-]{0,79}', release_id) or release_id in ('.', '..'):
        raise ValueError('Invalid release ID')
    if encoding not in ('gzip', 'identity'):
        raise ValueError('Unsupported encoding')
    if output.exists() or output.is_relative_to(release) or release.is_relative_to(output):
        raise ValueError('Output must be a new directory outside the input release')
    if base_url:
        url = urlsplit(base_url)
        if url.scheme != 'https' or not url.hostname or url.username or url.password or url.query or url.fragment or not base_url.endswith('/'):
            raise ValueError('Asset base URL must be HTTPS with a trailing slash and no credentials/query')
    unity = release / 'builds' / 'unified'
    original = json.loads(safe_file(unity, 'build.json').read_text(encoding='utf-8-sig'))
    pending, mapped = [], {}
    for key in KEYS:
        relative = original.get(key)
        source = safe_file(unity, relative)
        if not relative.startswith('Build/'):
            raise ValueError('Unity manifest must reference Build/ assets')
        suffix = Path(relative.removesuffix('.gz')).suffix
        if suffix not in ('.js', '.data', '.wasm'):
            raise ValueError('Unsupported Unity asset type')
        target = relative.removesuffix('.gz') if encoding == 'identity' else relative
        if encoding == 'gzip' and not target.endswith('.gz'):
            target += '.gz'
        mapped[key] = 'unified/' + target
        pending.append((source, 'unified/' + target, suffix, encoding == 'gzip'))
    for folder, prefix in [(unity / 'StreamingAssets', 'unified/StreamingAssets'),
                           (release / 'portraits', 'portraits')]:
        if not folder.exists():
            continue
        for source in sorted(folder.rglob('*')):
            if source.is_dir():
                continue
            relative = source.relative_to(folder).as_posix()
            source = safe_file(folder, relative)
            if source.suffix.lower() not in MIME:
                raise ValueError('Review unsupported asset before publishing: ' + relative)
            pending.append((source, prefix + '/' + relative, source.suffix.lower(), False))
    # Validate all paths/types before writing. Output remains on failure for inspection;
    # release.json is written last, so a partial export can never be mistaken for ready.
    output.mkdir(parents=True)
    entries = []
    for source, key, suffix, compressed in pending:
        content = source.read_bytes()
        raw = gzip.decompress(content) if source.name.endswith('.gz') else content
        if suffix == '.wasm' and not raw.startswith(b'\x00asm'):
            raise ValueError('Invalid WASM signature')
        body = (content if source.name.endswith('.gz') else gzip.compress(raw, mtime=0)) if compressed else raw
        target = output / 'assets' / key
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(body)
        entries.append({'key': key, 'bytes': len(body), 'sha256': hashlib.sha256(body).hexdigest(),
                        'contentType': MIME[suffix], 'contentEncoding': 'gzip' if compressed else None,
                        'cacheControl': 'public, max-age=31536000, immutable'})
    build = {k: v for k, v in original.items() if k not in KEYS}
    if base_url:
        build.update({key: base_url + path for key, path in mapped.items()})
        build['streamingAssetsUrl'] = base_url + 'unified/StreamingAssets'
        (output / 'build.cdn.json').write_text(json.dumps(build, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    shutil.copyfile(unity / 'build.json', output / 'build.local.json')
    manifest = {'format': 1, 'gameId': 'ky-nhan-hoi', 'releaseId': release_id,
                'encoding': encoding, 'unity': mapped, 'files': entries,
                'totalBytes': sum(item['bytes'] for item in entries)}
    (output / 'release.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    return manifest


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--release', type=Path, required=True, help='Unpacked cPanel release root')
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--release-id', required=True)
    parser.add_argument('--encoding', choices=['gzip', 'identity'], default='gzip')
    parser.add_argument('--base-url', help='Final immutable CDN prefix; omit until provider/domain is chosen')
    args = parser.parse_args()
    result = prepare(args.release, args.output, args.release_id, args.encoding, args.base_url)
    print(f"Prepared {len(result['files'])} assets, {result['totalBytes']} bytes. No upload or cleanup performed.")
