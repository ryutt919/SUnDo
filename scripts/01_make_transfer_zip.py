"""프로젝트를 다른 PC(Windows)로 옮기는 zip을 만든다.

담는 것: git이 추적하거나 무시 규칙에 걸리지 않은 파일, .git(커밋 이력과 브랜치 전체).
빼는 것: build, .dart_tool, local.properties 같은 다시 만들 수 있거나 이 기기 전용인 파일(.gitignore 기준).
--keystore를 주면 안드로이드 디버그 서명 키를 zip 안 `이전자료/`에 넣는다(같은 서명으로 덮어 설치하려면 필요).

macOS 파일 이름은 한글이 NFD로 저장될 수 있어 Windows에서 자모가 풀려 보이므로 NFC로 바꿔 담는다.

사용: python3 scripts/01_make_transfer_zip.py <저장소> <출력.zip> [--keystore ~/.android/debug.keystore]
"""
import argparse
import subprocess
import unicodedata
import zipfile
from pathlib import Path


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument('repo', type=Path)
    ap.add_argument('out', type=Path)
    ap.add_argument('--keystore', type=Path)
    a = ap.parse_args()
    repo = a.repo.resolve()
    root = repo.name

    listed = subprocess.run(
        ['git', '-C', str(repo), 'ls-files', '-z', '--cached', '--others', '--exclude-standard'],
        check=True, capture_output=True,
    ).stdout.decode().split('\0')
    files = [repo / p for p in listed if p and (repo / p).is_file()]  # 지운 채 커밋하지 않은 파일은 건너뛴다
    files += [p for p in (repo / '.git').rglob('*') if p.is_file()]

    with zipfile.ZipFile(a.out, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for f in files:
            name = unicodedata.normalize('NFC', f'{root}/{f.relative_to(repo).as_posix()}')
            z.write(f, name)
        if a.keystore:
            z.write(a.keystore.expanduser(), '이전자료/debug.keystore')
    print(f'{len(files)} files -> {a.out} ({a.out.stat().st_size / 1e6:.1f} MB)')


if __name__ == '__main__':
    main()
