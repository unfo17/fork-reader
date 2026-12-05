#!/usr/bin/env python3
"""Publish an Android release index hosted by the same GitHub repository."""

import argparse
import json
import re
import subprocess


BRANCH = 'reading-update-index'
REF = f'refs/heads/{BRANCH}'
TAG = re.compile(r'v\d+\.\d+\.\d+-readium-preview\.\d+\+\d+')
ASSET = re.compile(r'wenku8-readium-preview-[a-z0-9_-]+\.apk')
DIGEST = re.compile(r'sha256:[a-fA-F0-9]{64}')
ASSET_FIELDS = ('id', 'name', 'size', 'digest', 'browser_download_url')


def api(path, method='GET', payload=None):
    command = ['gh', 'api', path]
    if payload is not None:
        command += ['--method', method, '--input', '-']
    response = subprocess.check_output(
        command, text=True, input=None if payload is None else json.dumps(payload),
    )
    return json.loads(response)


def releases(repo, latest_tag):
    entries = []
    for release in api(f'{repo}/releases?per_page=20'):
        if release['draft'] or not TAG.fullmatch(release['tag_name']):
            continue
        assets = [
            {field: asset[field] for field in ASSET_FIELDS}
            for asset in release['assets']
            if asset['state'] == 'uploaded'
            and ASSET.fullmatch(asset['name'])
            and DIGEST.fullmatch(asset.get('digest') or '')
        ]
        if assets:
            entries.append({
                'tag_name': release['tag_name'],
                'draft': False,
                'prerelease': release['prerelease'],
                'body': release['body'] or '',
                'assets': assets,
            })
    if not any(entry['tag_name'] == latest_tag for entry in entries):
        raise SystemExit(f'{latest_tag} has no published Android APK with a digest')
    return entries


def publish(repository, latest_tag):
    repo = f'repos/{repository}'
    data = json.dumps(releases(repo, latest_tag), ensure_ascii=False, indent=2) + '\n'
    refs = api(f'{repo}/git/matching-refs/heads/{BRANCH}')
    parent = next((item['object']['sha'] for item in refs if item['ref'] == REF), None)
    tree = api(f'{repo}/git/trees', 'POST', {
        'tree': [{
            'path': 'releases.json', 'mode': '100644', 'type': 'blob', 'content': data,
        }],
    })['sha']
    commit = api(f'{repo}/git/commits', 'POST', {
        'message': f'Refresh Android update index for {latest_tag}',
        'tree': tree,
        'parents': [parent] if parent else [],
    })['sha']
    if parent:
        api(f'{repo}/git/refs/heads/{BRANCH}', 'PATCH', {'sha': commit, 'force': False})
    else:
        api(f'{repo}/git/refs', 'POST', {'ref': REF, 'sha': commit})
    print(f'Updated {repository}/{BRANCH} at {commit}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repo', required=True)
    parser.add_argument('--tag', required=True)
    args = parser.parse_args()
    if not re.fullmatch(r'[\w.-]+/[\w.-]+', args.repo) or not TAG.fullmatch(args.tag):
        parser.error('Expected a GitHub owner/repo and a Readium preview tag')
    publish(args.repo, args.tag)


if __name__ == '__main__':
    main()
