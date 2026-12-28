"""Build and verify a Ghostrunner Multiplayer player package from the development directory."""
from argparse import ArgumentParser
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZIP_DEFLATED, ZipFile

from lupa.lua54 import LuaRuntime

HERE = Path(__file__).resolve().parent

NAME = 'Ghostrunner-Multiplayer-v1.2-UGC.1-Win64'
SOURCE = HERE / 'Steam-P2P-Round7'
RELEASES = HERE / 'dist'
DOCUMENTS = ('用户使用方法.txt', 'LICENSE', 'THIRD_PARTY_NOTICES.txt')
SCRIPTS = (
    'animation', 'chat', 'combat_doors', 'delta-locomotion', 'delta-tracks', 'diagnostics', 'killrun', 'kills', 'lobby', 'main', 'mechanisms', 'radar', 'native-sword',
    'parkour-tracks', 'quaternius-motion', 'quaternius-tracks', 'scope', 'selected-sword-tracks', 'slide-tracks',
    'snapshots', 'teammate_hud_state', 'teammate_native', 'teammate_overlay', 'teammate_outline', 'teammate_umg', 'preferences', 'native_settings', 'teammate_actions',
    'vr_progress', 'vr_bricks', 'vr_panels', 'vr_sync',
)


def package_files():
    yield from DOCUMENTS
    yield from (
        'Play Online.cmd', 'Play Online (DX12).cmd', 'Run.ps1', 'main.lua', 'SteamCheck.dll',
        'loader/dwmapi.dll', 'loader/ue4ss/UE4SS.dll', 'loader/Fix11.sha256',
        'loader/ue4ss/UE4SS-settings.ini', 'loader/ue4ss/LICENSE',
    )
    for name in SCRIPTS:
        yield f'Scripts/{name}.lua'
    for seat, peer in [('host', '加入方'), ('join', '房主')]:
        for image in ['icon', 'head-icon', 'name-' + peer.encode('utf-8').hex()]:
            yield f'Hud/{seat}/teammate-{image}.png'
            yield f'Hud/{seat}/teammate-{image}-dead.png'
        yield f'Hud/{seat}/teammate-role.png'
        yield f'Hud/{seat}/teammate-status-dead.png'
        yield f'Hud/{seat}/teammate-rally.png'
    for seat in ('host', 'join', '3', '4'):
        yield f'Hud/{seat}/teammate-radar.png'
        for image in ('hex', 'dead', 'line', 'ptr'):
            yield f'Hud/{seat}/teammate-n1-{image}.png'
    for seat in ('3', '4'):
        for image in ('icon', 'role', 'status-dead', 'rally'):
            yield f'Hud/{seat}/teammate-{image}.png'
    for ui in (
        'lvl-btn', 'lvl-btn-active', 'oml-btn', 'oml-btn-primary', 'nav-pill', 'nav-pill-primary',
        'card-classic', 'card-classic-active', 'card-expert', 'card-expert-active', 'card-killrun', 'card-killrun-active',
        'code-card', 'modal-card', 'busy-card', 'team-card', 'settings-card', 'room-card', 'preview-banner',
        'chat-icon-msg', 'chat-icon-join', 'chat-icon-level', 'chat-icon-leave',
        'chat-panel-a', 'chat-strip-a', 'notice-card-a', 'notice-card-warn-a',
        'nameplate-bg-n1', 'nameplate-bg-dead-n1', 'nameplate-line-dead-n1', 'nameplate-ptr-dead-n1',
    ):
        yield f'Ui/{ui}.png'


def build(stage):
    lua = LuaRuntime(encoding=None)
    compile_module = lua.eval('function(src, name) return string.dump(assert(load(src, name, "t")), true) end')
    verify_module = lua.eval('''function(data, name)
        local fn = assert(load(data, name, "b"))
        assert(string.dump(fn, true) == data, name .. " contains debug information")
    end''')
    verify_template = lua.eval('function(src) assert(load(src, "@main.lua", "t")) end')
    names = sorted(package_files(), key=str.lower)
    folder = stage / NAME
    archive = stage / f'{NAME}.zip'
    with ZipFile(archive, 'x', compression=ZIP_DEFLATED, compresslevel=9) as output:
        for name in names:
            source = (HERE if name in DOCUMENTS else SOURCE) / name
            if source.resolve(strict=True) != source or not source.is_file():
                raise ValueError(f'Expected a regular package file: {source}')
            data = source.read_bytes()
            if name.startswith('Scripts/'):
                data = compile_module(data, name.encode('ascii'))
            elif name == 'main.lua':
                if data.count(b'@PROBE_TOKEN@') != 1 or data.count(b'@TEXTURE_FOLDER@') != 1:
                    raise ValueError('Invalid launcher placeholders in main.lua')
                template = data.replace(b'@PROBE_TOKEN@', b'0' * 32)
                verify_template(template.replace(b'@TEXTURE_FOLDER@', 'C:/联机测试/'.encode('utf-8')))
            target = folder / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            output.write(target, f'{NAME}/{name}')

    with ZipFile(archive) as package:
        if package.namelist() != [f'{NAME}/{name}' for name in names]:
            raise ValueError('ZIP contents differ from the allowlist')
        for name in names:
            data = package.read(f'{NAME}/{name}')
            if data != (folder / name).read_bytes():
                raise ValueError(f'ZIP differs from directory: {name}')
            if name.startswith('Scripts/'):
                verify_module(data, name.encode('ascii'))
    print(f'Verified {len(names)} files, {len(SCRIPTS)} stripped Lua 5.4 modules and launcher template')
    print('SHA256', sha256(archive.read_bytes()).hexdigest())
    return folder, archive


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=RELEASES, help='Parent directory for the package and ZIP')
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    folder = output / NAME
    archive = output / f'{NAME}.zip'
    for path in (folder, archive):
        if path.exists() or path.is_symlink():
            raise FileExistsError(f'Destination exists: {path}')
    with TemporaryDirectory(dir=output, prefix='.round7-') as temp:
        stage = Path(temp).resolve()
        if stage.parent != output:
            raise ValueError(f'Unexpected staging directory: {stage}')
        staged_folder, staged_zip = build(stage)
        staged_folder.rename(folder)
        try:
            staged_zip.rename(archive)
        except OSError:
            folder.rename(staged_folder)
            raise
    print(folder)
    print(archive)


if __name__ == '__main__':
    main()
